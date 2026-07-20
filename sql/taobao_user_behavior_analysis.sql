-- Taobao UserBehavior Analysis
-- 数据源：阿里 UserBehavior 用户行为数据集
-- 原始完整数据约 1 亿条，本项目基于 100 万条样本记录进行分析
-- 字段：user_id, item_id, category_id, behavior_type, behavior_timestamp
-- 行为类型：pv 浏览, fav 收藏, cart 加购, buy 购买
-- 注意：数据没有金额字段，因此不分析 GMV、销售额、客单价和利润
-- 样本说明：由于本地计算资源限制，本项目基于 100 万行行为记录样本进行分析
-- 结果主要用于展示数据清洗、指标构建和可视化分析方法，不代表完整数据集的总体结论
-- 口径说明：购买/浏览指标和多次购买指标均为行为层面的代理指标
-- 不代表严格的用户路径转化率或订单级长期复购率





USE taobao_behavior;


-- 00. 时区设置
-- FROM_UNIXTIME 会受到 MySQL 会话时区影响，这里统一使用东八区时间
SET time_zone = '+08:00';


-- 00.1 检查当前时区
SELECT
    @@session.time_zone AS session_time_zone,
    @@global.time_zone AS global_time_zone;





-- 01. 原始表检查


-- 01.1 字段结构
DESCRIBE user_behavior_1m;


-- 01.2 原始行数
SELECT
    COUNT(*) AS raw_row_cnt
FROM user_behavior_1m;


-- 01.3 原始数据预览
SELECT *
FROM user_behavior_1m
LIMIT 10;





-- 02. 数据质量检查


-- 02.1 关键字段空值和异常时间戳
SELECT
    COUNT(*) AS total_rows,
    SUM(user_id IS NULL) AS null_user_id,
    SUM(item_id IS NULL) AS null_item_id,
    SUM(category_id IS NULL) AS null_category_id,
    SUM(behavior_type IS NULL) AS null_behavior_type,
    SUM(behavior_timestamp IS NULL) AS null_behavior_timestamp,
    SUM(behavior_timestamp <= 0) AS invalid_timestamp
FROM user_behavior_1m;


-- 02.2 行为类型分布
SELECT
    LOWER(TRIM(behavior_type)) AS behavior_type,
    COUNT(*) AS row_cnt,

    ROUND(
        COUNT(*) * 100.0 /
        NULLIF((SELECT COUNT(*) FROM user_behavior_1m), 0),
        2
    ) AS pct

FROM user_behavior_1m
GROUP BY LOWER(TRIM(behavior_type))
ORDER BY row_cnt DESC;


-- 02.3 原始时间范围
SELECT
    MIN(FROM_UNIXTIME(behavior_timestamp)) AS min_time,
    MAX(FROM_UNIXTIME(behavior_timestamp)) AS max_time
FROM user_behavior_1m
WHERE behavior_timestamp IS NOT NULL
  AND behavior_timestamp > 0;


-- 02.4 每日数据量，检查异常日期
SELECT
    DATE(FROM_UNIXTIME(behavior_timestamp)) AS behavior_date,
    COUNT(*) AS row_cnt
FROM user_behavior_1m
WHERE behavior_timestamp IS NOT NULL
  AND behavior_timestamp > 0
GROUP BY DATE(FROM_UNIXTIME(behavior_timestamp))
ORDER BY behavior_date;





-- 03. 清洗明细表
-- 保留官方主要时间窗口，统一行为类型，并拆出日期和小时字段


-- 03.1 创建清洗表
-- 一行代表一次有效用户行为
-- 清洗内容：去除关键字段为空、时间戳异常、行为类型异常、官方时间窗口外的数据
-- 新增 behavior_time、behavior_date、behavior_hour，方便后续按时间分析
DROP TABLE IF EXISTS user_behavior_clean;

CREATE TABLE user_behavior_clean AS
SELECT
    user_id,                                             -- 用户ID
    item_id,                                             -- 商品ID
    category_id,                                         -- 商品类目ID

    LOWER(TRIM(behavior_type)) AS behavior_type,         -- 标准化行为类型

    behavior_timestamp,                                  -- 原始 Unix 时间戳
    FROM_UNIXTIME(behavior_timestamp) AS behavior_time,  -- 转换后的完整时间
    DATE(FROM_UNIXTIME(behavior_timestamp)) AS behavior_date, -- 行为日期
    HOUR(FROM_UNIXTIME(behavior_timestamp)) AS behavior_hour   -- 行为小时

FROM user_behavior_1m

WHERE user_id IS NOT NULL
  AND item_id IS NOT NULL
  AND category_id IS NOT NULL
  AND behavior_type IS NOT NULL
  AND behavior_timestamp IS NOT NULL
  AND behavior_timestamp > 0
  AND LOWER(TRIM(behavior_type)) IN ('pv', 'fav', 'cart', 'buy')
  AND DATE(FROM_UNIXTIME(behavior_timestamp))
      BETWEEN '2017-11-25' AND '2017-12-03';


-- 03.2 清洗后行数
SELECT
    COUNT(*) AS clean_row_cnt
FROM user_behavior_clean;


-- 03.3 清洗后时间范围
SELECT
    MIN(behavior_time) AS start_time,
    MAX(behavior_time) AS end_time
FROM user_behavior_clean;


-- 03.4 清洗后行为类型分布
SELECT
    behavior_type,
    COUNT(*) AS behavior_cnt,

    ROUND(
        COUNT(*) * 100.0 /
        NULLIF((SELECT COUNT(*) FROM user_behavior_clean), 0),
        2
    ) AS behavior_pct

FROM user_behavior_clean
GROUP BY behavior_type
ORDER BY behavior_cnt DESC;


-- 03.5 清洗后每日数据量
SELECT
    behavior_date,
    COUNT(*) AS row_cnt
FROM user_behavior_clean
GROUP BY behavior_date
ORDER BY behavior_date;


-- 03.6 清洗表预览
SELECT *
FROM user_behavior_clean
LIMIT 10;





-- 04. 索引
-- 后续主要按用户、商品、类目、日期和行为类型聚合


-- 04.1 创建索引
ALTER TABLE user_behavior_clean
ADD INDEX idx_user_id (user_id),
ADD INDEX idx_item_id (item_id),
ADD INDEX idx_category_id (category_id),
ADD INDEX idx_behavior_type (behavior_type),
ADD INDEX idx_behavior_date (behavior_date),
ADD INDEX idx_user_behavior (user_id, behavior_type);


-- 04.2 检查索引
SHOW INDEX FROM user_behavior_clean;





-- 05. 总览指标
-- 用于 Power BI 总览卡片


-- 05.1 创建总览表
-- 汇总样本整体规模、行为分布、购买用户占比和基础行为指标
DROP TABLE IF EXISTS overview_summary;

CREATE TABLE overview_summary AS
SELECT
    COUNT(*) AS behavior_cnt,                         -- 总行为次数
    COUNT(DISTINCT user_id) AS user_cnt,              -- 活跃用户数
    COUNT(DISTINCT item_id) AS item_cnt,              -- 商品数
    COUNT(DISTINCT category_id) AS category_cnt,      -- 类目数

    SUM(behavior_type = 'pv') AS pv_cnt,              -- 浏览次数
    SUM(behavior_type = 'fav') AS fav_cnt,            -- 收藏次数
    SUM(behavior_type = 'cart') AS cart_cnt,          -- 加购次数
    SUM(behavior_type = 'buy') AS buy_cnt,            -- 购买次数

    COUNT(
        DISTINCT CASE
            WHEN behavior_type = 'buy' THEN user_id
        END
    ) AS buyer_cnt,                                   -- 购买用户数

    ROUND(
        COUNT(
            DISTINCT CASE
                WHEN behavior_type = 'buy' THEN user_id
            END
        ) * 1.0 /
        NULLIF(COUNT(DISTINCT user_id), 0),
        4
    ) AS buyer_rate,                                  -- 购买用户占比

    ROUND(
        SUM(behavior_type = 'buy') * 1.0 /
        NULLIF(SUM(behavior_type = 'pv'), 0),
        4
    ) AS pv_to_buy_rate,                              -- 购买/浏览行为比

    ROUND(
        COUNT(*) * 1.0 /
        NULLIF(COUNT(DISTINCT user_id), 0),
        2
    ) AS avg_behavior_per_user,                       -- 人均行为次数

    ROUND(
        SUM(behavior_type = 'pv') * 1.0 /
        NULLIF(COUNT(DISTINCT user_id), 0),
        2
    ) AS avg_pv_per_user                              -- 人均浏览次数

FROM user_behavior_clean;


-- 05.2 查看总览指标
SELECT *
FROM overview_summary;





-- 06. 每日行为趋势
-- 按日期观察活跃用户、浏览、加购和购买变化


-- 06.1 创建每日行为汇总表
-- 一行代表一天
DROP TABLE IF EXISTS daily_behavior_summary;

CREATE TABLE daily_behavior_summary AS
SELECT
    behavior_date,                                  -- 行为日期

    COUNT(*) AS behavior_cnt,                       -- 当天总行为次数
    COUNT(DISTINCT user_id) AS active_user_cnt,     -- 当天活跃用户数

    SUM(behavior_type = 'pv') AS pv_cnt,            -- 当天浏览次数
    SUM(behavior_type = 'fav') AS fav_cnt,          -- 当天收藏次数
    SUM(behavior_type = 'cart') AS cart_cnt,        -- 当天加购次数
    SUM(behavior_type = 'buy') AS buy_cnt,          -- 当天购买次数

    COUNT(
        DISTINCT CASE
            WHEN behavior_type = 'buy' THEN user_id
        END
    ) AS buyer_cnt,                                 -- 当天购买用户数

    ROUND(
        COUNT(
            DISTINCT CASE
                WHEN behavior_type = 'buy' THEN user_id
            END
        ) * 1.0 /
        NULLIF(COUNT(DISTINCT user_id), 0),
        4
    ) AS buyer_rate,                                -- 当天购买用户占比

    ROUND(
        SUM(behavior_type = 'buy') * 1.0 /
        NULLIF(SUM(behavior_type = 'pv'), 0),
        4
    ) AS pv_to_buy_rate                             -- 当天购买/浏览行为比

FROM user_behavior_clean
GROUP BY behavior_date;


-- 06.2 每日趋势
SELECT *
FROM daily_behavior_summary
ORDER BY behavior_date;


-- 06.3 购买次数最高日期
SELECT *
FROM daily_behavior_summary
ORDER BY buy_cnt DESC
LIMIT 5;


-- 06.4 每日购买/浏览行为比排名
SELECT *
FROM daily_behavior_summary
WHERE pv_cnt >= 1000
ORDER BY pv_to_buy_rate DESC
LIMIT 5;





-- 07. 小时行为趋势
-- 观察一天内的活跃高峰和购买高峰


-- 07.1 创建小时行为汇总表
-- 一行代表一个小时段
DROP TABLE IF EXISTS hourly_behavior_summary;

CREATE TABLE hourly_behavior_summary AS
SELECT
    behavior_hour,                                  -- 行为小时，0-23

    COUNT(*) AS behavior_cnt,                       -- 该小时段总行为次数
    COUNT(DISTINCT user_id) AS active_user_cnt,     -- 该小时段活跃用户数

    SUM(behavior_type = 'pv') AS pv_cnt,            -- 该小时段浏览次数
    SUM(behavior_type = 'fav') AS fav_cnt,          -- 该小时段收藏次数
    SUM(behavior_type = 'cart') AS cart_cnt,        -- 该小时段加购次数
    SUM(behavior_type = 'buy') AS buy_cnt,          -- 该小时段购买次数

    COUNT(
        DISTINCT CASE
            WHEN behavior_type = 'buy' THEN user_id
        END
    ) AS buyer_cnt,                                 -- 该小时段购买用户数

    ROUND(
        COUNT(
            DISTINCT CASE
                WHEN behavior_type = 'buy' THEN user_id
            END
        ) * 1.0 /
        NULLIF(COUNT(DISTINCT user_id), 0),
        4
    ) AS buyer_rate,                                -- 该小时段购买用户占比

    ROUND(
        SUM(behavior_type = 'buy') * 1.0 /
        NULLIF(SUM(behavior_type = 'pv'), 0),
        4
    ) AS pv_to_buy_rate                             -- 该小时段购买/浏览行为比

FROM user_behavior_clean
GROUP BY behavior_hour;


-- 07.2 小时趋势
SELECT *
FROM hourly_behavior_summary
ORDER BY behavior_hour;


-- 07.3 行为量最高小时
SELECT *
FROM hourly_behavior_summary
ORDER BY behavior_cnt DESC
LIMIT 5;


-- 07.4 购买次数最高小时
SELECT *
FROM hourly_behavior_summary
ORDER BY buy_cnt DESC
LIMIT 5;


-- 07.5 小时购买/浏览行为比排名
SELECT *
FROM hourly_behavior_summary
WHERE pv_cnt >= 1000
ORDER BY pv_to_buy_rate DESC
LIMIT 5;





-- 08. 用户行为分布与相对比例
-- 整体行为口径，不是严格的同一用户同一商品路径转化


-- 08.1 创建用户行为分布表
-- 一行代表一种行为类型
-- 表名保留 behavior_funnel_summary，但不是严格路径漏斗
DROP TABLE IF EXISTS behavior_funnel_summary;

CREATE TABLE behavior_funnel_summary AS
SELECT
    f.step_no,                                     -- 展示顺序
    f.behavior_type,                               -- 行为类型编码
    f.behavior_name,                               -- 行为类型中文名称
    f.behavior_cnt,                                -- 该行为类型的行为次数
    f.user_cnt,                                    -- 发生过该行为的用户数

    ROUND(
        f.behavior_cnt * 1.0 /
        NULLIF(pv.behavior_cnt, 0),
        4
    ) AS behavior_rate_from_pv,                    -- 相对浏览的行为次数比例

    ROUND(
        f.user_cnt * 1.0 /
        NULLIF(pv.user_cnt, 0),
        4
    ) AS user_rate_from_pv                         -- 相对浏览的用户覆盖比例

FROM (
    SELECT
        1 AS step_no,
        'pv' AS behavior_type,
        '浏览' AS behavior_name,
        COUNT(*) AS behavior_cnt,
        COUNT(DISTINCT user_id) AS user_cnt
    FROM user_behavior_clean
    WHERE behavior_type = 'pv'

    UNION ALL

    SELECT
        2 AS step_no,
        'fav' AS behavior_type,
        '收藏' AS behavior_name,
        COUNT(*) AS behavior_cnt,
        COUNT(DISTINCT user_id) AS user_cnt
    FROM user_behavior_clean
    WHERE behavior_type = 'fav'

    UNION ALL

    SELECT
        3 AS step_no,
        'cart' AS behavior_type,
        '加购' AS behavior_name,
        COUNT(*) AS behavior_cnt,
        COUNT(DISTINCT user_id) AS user_cnt
    FROM user_behavior_clean
    WHERE behavior_type = 'cart'

    UNION ALL

    SELECT
        4 AS step_no,
        'buy' AS behavior_type,
        '购买' AS behavior_name,
        COUNT(*) AS behavior_cnt,
        COUNT(DISTINCT user_id) AS user_cnt
    FROM user_behavior_clean
    WHERE behavior_type = 'buy'
) f

CROSS JOIN (
    SELECT
        COUNT(*) AS behavior_cnt,
        COUNT(DISTINCT user_id) AS user_cnt
    FROM user_behavior_clean
    WHERE behavior_type = 'pv'
) pv;


-- 08.2 查看用户行为分布结果
SELECT *
FROM behavior_funnel_summary
ORDER BY step_no;





-- 09. 类目转化分析
-- 看不同类目的浏览、购买和行为表现


-- 09.1 创建类目转化汇总表
-- 一行代表一个类目
DROP TABLE IF EXISTS category_conversion_summary;

CREATE TABLE category_conversion_summary AS
SELECT
    category_id,                                      -- 商品类目ID

    COUNT(*) AS behavior_cnt,                         -- 该类目总行为次数
    COUNT(DISTINCT user_id) AS user_cnt,              -- 该类目活跃用户数

    SUM(behavior_type = 'pv') AS pv_cnt,              -- 该类目浏览次数
    SUM(behavior_type = 'fav') AS fav_cnt,            -- 该类目收藏次数
    SUM(behavior_type = 'cart') AS cart_cnt,          -- 该类目加购次数
    SUM(behavior_type = 'buy') AS buy_cnt,            -- 该类目购买次数

    COUNT(
        DISTINCT CASE
            WHEN behavior_type = 'buy' THEN user_id
        END
    ) AS buyer_cnt,                                   -- 该类目购买用户数

    ROUND(
        SUM(behavior_type = 'buy') * 1.0 /
        NULLIF(SUM(behavior_type = 'pv'), 0),
        4
    ) AS pv_to_buy_rate,                              -- 该类目购买/浏览行为比

    ROUND(
        COUNT(
            DISTINCT CASE
                WHEN behavior_type = 'buy' THEN user_id
            END
        ) * 1.0 /
        NULLIF(COUNT(DISTINCT user_id), 0),
        4
    ) AS buyer_rate                                   -- 该类目购买用户占比

FROM user_behavior_clean
GROUP BY category_id;


-- 09.2 类目数量
SELECT
    COUNT(*) AS category_cnt
FROM category_conversion_summary;


-- 09.3 浏览量最高类目
SELECT *
FROM category_conversion_summary
ORDER BY pv_cnt DESC
LIMIT 20;


-- 09.4 购买次数最高类目
SELECT *
FROM category_conversion_summary
ORDER BY buy_cnt DESC
LIMIT 20;


-- 09.5 购买/浏览行为比较高的类目
-- 过滤低浏览量类目，避免小样本导致购买/浏览行为比虚高
SELECT *
FROM category_conversion_summary
WHERE pv_cnt >= 1000
ORDER BY pv_to_buy_rate DESC
LIMIT 20;


-- 09.6 高浏览、低购买表现类目
SELECT *
FROM category_conversion_summary
WHERE pv_cnt >= 1000
ORDER BY pv_to_buy_rate ASC, pv_cnt DESC
LIMIT 20;





-- 10. 商品表现分析
-- 商品粒度更细，购买/浏览行为比分析需要注意小样本问题


-- 10.1 检查一个商品是否对应多个类目
SELECT
    item_id,
    COUNT(DISTINCT category_id) AS category_cnt
FROM user_behavior_clean
GROUP BY item_id
HAVING COUNT(DISTINCT category_id) > 1
LIMIT 20;


-- 10.2 统计多类目商品数量
SELECT
    COUNT(*) AS multi_category_item_cnt
FROM (
    SELECT
        item_id
    FROM user_behavior_clean
    GROUP BY item_id
    HAVING COUNT(DISTINCT category_id) > 1
) t;


-- 10.3 创建商品表现汇总表
-- 一行代表一个商品
-- 由于样本中存在部分商品对应多个类目的情况，这里不强行保留 category_id
DROP TABLE IF EXISTS item_behavior_summary;

CREATE TABLE item_behavior_summary AS
SELECT
    item_id,                                         -- 商品ID

    COUNT(*) AS behavior_cnt,                        -- 该商品总行为次数
    COUNT(DISTINCT user_id) AS user_cnt,             -- 该商品互动用户数

    SUM(behavior_type = 'pv') AS pv_cnt,             -- 该商品浏览次数
    SUM(behavior_type = 'fav') AS fav_cnt,           -- 该商品收藏次数
    SUM(behavior_type = 'cart') AS cart_cnt,         -- 该商品加购次数
    SUM(behavior_type = 'buy') AS buy_cnt,           -- 该商品购买次数

    COUNT(
        DISTINCT CASE
            WHEN behavior_type = 'buy' THEN user_id
        END
    ) AS buyer_cnt,                                  -- 该商品购买用户数

    ROUND(
        SUM(behavior_type = 'buy') * 1.0 /
        NULLIF(SUM(behavior_type = 'pv'), 0),
        4
    ) AS pv_to_buy_rate,                             -- 该商品购买/浏览行为比

    ROUND(
        COUNT(
            DISTINCT CASE
                WHEN behavior_type = 'buy' THEN user_id
            END
        ) * 1.0 /
        NULLIF(COUNT(DISTINCT user_id), 0),
        4
    ) AS buyer_rate                                  -- 该商品购买用户占比

FROM user_behavior_clean
GROUP BY item_id;


-- 10.4 商品数量
SELECT
    COUNT(*) AS item_cnt
FROM item_behavior_summary;


-- 10.5 浏览量最高商品
SELECT *
FROM item_behavior_summary
ORDER BY pv_cnt DESC
LIMIT 20;


-- 10.6 购买次数最高商品
SELECT *
FROM item_behavior_summary
ORDER BY buy_cnt DESC
LIMIT 20;


-- 10.7 购买/浏览行为比较高的商品
-- 过滤低浏览量商品，避免小样本导致购买/浏览行为比虚高
SELECT *
FROM item_behavior_summary
WHERE pv_cnt >= 50
ORDER BY pv_to_buy_rate DESC
LIMIT 20;


-- 10.8 高浏览、低购买表现商品
SELECT *
FROM item_behavior_summary
WHERE pv_cnt >= 50
ORDER BY pv_to_buy_rate ASC, pv_cnt DESC
LIMIT 20;





-- 11. 用户购买与多次购买分析
-- 一行代表一个用户
-- 用于分析用户购买次数、购买用户占比和多次购买情况


-- 11.1 创建用户购买汇总表
DROP TABLE IF EXISTS user_purchase_summary;

CREATE TABLE user_purchase_summary AS
SELECT
    user_id,                                             -- 用户ID

    COUNT(*) AS behavior_cnt,                            -- 该用户总行为次数
    COUNT(DISTINCT behavior_date) AS active_day_cnt,     -- 该用户活跃天数

    SUM(behavior_type = 'pv') AS pv_cnt,                 -- 该用户浏览次数
    SUM(behavior_type = 'fav') AS fav_cnt,               -- 该用户收藏次数
    SUM(behavior_type = 'cart') AS cart_cnt,             -- 该用户加购次数
    SUM(behavior_type = 'buy') AS buy_cnt,               -- 该用户购买次数

    COUNT(
        DISTINCT CASE
            WHEN behavior_type = 'buy' THEN item_id
        END
    ) AS bought_item_cnt,                               -- 购买过的不同商品数

    MIN(behavior_time) AS first_behavior_time,          -- 第一次行为时间
    MAX(behavior_time) AS last_behavior_time,           -- 最后一次行为时间

    MIN(
        CASE
            WHEN behavior_type = 'buy' THEN behavior_time
        END
    ) AS first_buy_time,                                -- 第一次购买时间

    MAX(
        CASE
            WHEN behavior_type = 'buy' THEN behavior_time
        END
    ) AS last_buy_time,                                 -- 最后一次购买时间

    CASE
        WHEN SUM(behavior_type = 'buy') > 0 THEN 1
        ELSE 0
    END AS is_buyer,                                    -- 是否购买用户

    CASE
        WHEN SUM(behavior_type = 'buy') >= 2 THEN 1
        ELSE 0
    END AS is_repeat_buyer                              -- 是否样本期多次购买行为用户

FROM user_behavior_clean
GROUP BY user_id;


-- 11.2 用户数量
SELECT
    COUNT(*) AS user_cnt
FROM user_purchase_summary;


-- 11.3 购买次数最多用户
SELECT *
FROM user_purchase_summary
WHERE is_buyer = 1
ORDER BY buy_cnt DESC
LIMIT 20;


-- 11.4 购买和多次购买核心指标表
-- 一行代表整体用户购买与多次购买指标
-- 用于 Power BI KPI 卡片
DROP TABLE IF EXISTS user_purchase_kpi_summary;

CREATE TABLE user_purchase_kpi_summary AS
SELECT
    COUNT(*) AS user_cnt,                              -- 总用户数
    SUM(is_buyer) AS buyer_cnt,                        -- 购买用户数
    SUM(is_repeat_buyer) AS repeat_buyer_cnt,          -- 多次购买用户数

    ROUND(
        SUM(is_buyer) * 1.0 /
        NULLIF(COUNT(*), 0),
        4
    ) AS buyer_rate,                                   -- 购买用户占比

    ROUND(
        SUM(is_repeat_buyer) * 1.0 /
        NULLIF(SUM(is_buyer), 0),
        4
    ) AS repurchase_rate,                              -- 样本期多次购买用户占比

    SUM(buy_cnt) AS total_buy_cnt,                     -- 总购买次数

    ROUND(
        SUM(buy_cnt) * 1.0 /
        NULLIF(SUM(is_buyer), 0),
        2
    ) AS avg_buy_cnt_per_buyer                         -- 购买用户人均购买次数

FROM user_purchase_summary;


-- 11.5 查看购买和多次购买核心指标
SELECT *
FROM user_purchase_kpi_summary;


-- 11.6 用户购买次数分布表
-- 按购买次数分组
DROP TABLE IF EXISTS user_buy_cnt_distribution;

CREATE TABLE user_buy_cnt_distribution AS
SELECT
    buy_cnt_group,                                     -- 购买次数分组
    sort_id,                                           -- 分组排序字段
    COUNT(*) AS user_cnt                               -- 该分组用户数

FROM (
    SELECT
        user_id,

        CASE
            WHEN buy_cnt = 0 THEN '0'
            WHEN buy_cnt = 1 THEN '1'
            WHEN buy_cnt BETWEEN 2 AND 3 THEN '2-3'
            WHEN buy_cnt BETWEEN 4 AND 5 THEN '4-5'
            ELSE '6+'
        END AS buy_cnt_group,

        CASE
            WHEN buy_cnt = 0 THEN 1
            WHEN buy_cnt = 1 THEN 2
            WHEN buy_cnt BETWEEN 2 AND 3 THEN 3
            WHEN buy_cnt BETWEEN 4 AND 5 THEN 4
            ELSE 5
        END AS sort_id

    FROM user_purchase_summary
) t

GROUP BY buy_cnt_group, sort_id;


-- 11.7 查看用户购买次数分布
SELECT *
FROM user_buy_cnt_distribution
ORDER BY sort_id;





-- 12. 结果表检查
-- 检查主要结果表是否成功生成，以及行数是否符合预期


-- 12.1 当前数据库表
SHOW TABLES;


-- 12.2 主要结果表行数
SELECT 'overview_summary' AS table_name, COUNT(*) AS row_cnt FROM overview_summary
UNION ALL
SELECT 'daily_behavior_summary', COUNT(*) FROM daily_behavior_summary
UNION ALL
SELECT 'hourly_behavior_summary', COUNT(*) FROM hourly_behavior_summary
UNION ALL
SELECT 'behavior_funnel_summary', COUNT(*) FROM behavior_funnel_summary
UNION ALL
SELECT 'category_conversion_summary', COUNT(*) FROM category_conversion_summary
UNION ALL
SELECT 'item_behavior_summary', COUNT(*) FROM item_behavior_summary
UNION ALL
SELECT 'user_purchase_summary', COUNT(*) FROM user_purchase_summary
UNION ALL
SELECT 'user_purchase_kpi_summary', COUNT(*) FROM user_purchase_kpi_summary
UNION ALL
SELECT 'user_buy_cnt_distribution', COUNT(*) FROM user_buy_cnt_distribution;


-- 12.3 Power BI 建议导入表
-- overview_summary
-- daily_behavior_summary
-- hourly_behavior_summary
-- behavior_funnel_summary
-- category_conversion_summary
-- item_behavior_summary
-- user_purchase_summary
-- user_purchase_kpi_summary
-- user_buy_cnt_distribution


