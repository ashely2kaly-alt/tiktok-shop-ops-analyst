-- ============================================================
-- TikTok Shop 店铺运营 & GMV Max 广告分析 — Supabase PostgreSQL 建表脚本
-- 使用方法：在 Supabase Dashboard -> SQL Editor 中直接粘贴运行即可
-- ============================================================

-- 1. 店铺与主链接/SKU 维表（管理多站点、币种、盈亏平衡线）
CREATE TABLE IF NOT EXISTS dim_shop_product (
    product_key        TEXT PRIMARY KEY,               -- 业务唯一键，如 'SHOP_UK_MAIN', 'SHOP_US_MAIN'
    shop_code          TEXT NOT NULL,                  -- 站点代码: 'UK' | 'US'
    product_name       TEXT NOT NULL,                  -- 展示名，如 '英区主链接'
    platform_item_id   TEXT,                           -- TikTok Shop 商品 ID
    fulfillment_mode   TEXT DEFAULT 'FBT',             -- 'FBT' | 'FBA' | '3PL'
    shop_currency      TEXT NOT NULL DEFAULT 'GBP',    -- 店铺成交币种: 'GBP' | 'USD'
    ad_currency        TEXT NOT NULL DEFAULT 'USD',    -- 广告账户币种: 'USD' | 'GBP'
    breakeven_roi      NUMERIC(6,2) DEFAULT 3.50,      -- 保本 ROI 红线（按净利与佣金核算）
    target_roi_floor   NUMERIC(6,2) DEFAULT 4.00,      -- 健康目标 ROI 下限
    dingtalk_option_id TEXT,                           -- 对应钉钉 AI 表格「产品」单选 ID
    is_active          BOOLEAN DEFAULT TRUE,
    updated_at         TIMESTAMPTZ DEFAULT NOW()
);

-- 2. 视频静态维表（1万+视频的静态信息只存 1 份，不按天重复）
CREATE TABLE IF NOT EXISTS dim_video (
    video_id           TEXT PRIMARY KEY,               -- TikTok Video ID（长数字必须用 TEXT 防精度丢失）
    shop_code          TEXT NOT NULL,                  -- 'UK' | 'US'
    product_key        TEXT REFERENCES dim_shop_product(product_key),
    creator_id         TEXT,                           -- 达人 ID
    creator_name       TEXT,                           -- 达人账号名
    creator_tier       TEXT,                           -- 'Nano(<10k)' | 'Micro(10k-100k)' | 'Mid' | 'Macro' | 'InHouse'
    is_inhouse         BOOLEAN DEFAULT FALSE,          -- TRUE=品牌自制视频，FALSE=联盟达人视频
    video_title        TEXT,                           -- 视频标题/文案
    posted_at          TIMESTAMPTZ,                    -- 视频发布时间
    hook_tag           TEXT,                           -- 前3秒钩子标签
    script_angle       TEXT,                           -- 卖点角度（痛点/对比/送礼/测评等）
    exclude_in_gmvmax  BOOLEAN DEFAULT FALSE,          -- 是否已在 GMV Max 中手动排除
    first_seen_at      TIMESTAMPTZ DEFAULT NOW(),
    updated_at         TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_dim_video_shop_posted ON dim_video (shop_code, posted_at DESC);
CREATE INDEX IF NOT EXISTS idx_dim_video_creator ON dim_video (creator_id);

-- 3. 店铺/主链接日度大盘与硬伤监控表（对应钉钉「运营记录」）
CREATE TABLE IF NOT EXISTS fact_shop_daily (
    stat_date             DATE NOT NULL,
    product_key           TEXT NOT NULL REFERENCES dim_shop_product(product_key),
    shop_code             TEXT NOT NULL,

    -- 成交与转化核心
    total_gmv             NUMERIC(12,2) DEFAULT 0,     -- 总 GMV（店铺原币种）
    total_gmv_usd         NUMERIC(12,2),               -- 折算 USD 口径（用于与 USD 广告直接对齐）
    fx_rate_to_usd        NUMERIC(10,6) DEFAULT 1.0,   -- 当日汇率
    total_orders          INTEGER DEFAULT 0,
    unique_buyers         INTEGER DEFAULT 0,
    add_to_carts          INTEGER DEFAULT 0,
    sku_qty_map           JSONB DEFAULT '{}'::JSONB,   -- 规格销量 JSON，如 {"SKU_A": 6, "SKU_B": 2}

    -- 流量渠道拆解
    total_impressions     BIGINT DEFAULT 0,
    total_clicks          BIGINT DEFAULT 0,
    affiliate_video_cnt   INTEGER DEFAULT 0,           -- 当日新发达人视频数
    affiliate_impressions BIGINT DEFAULT 0,
    affiliate_clicks      BIGINT DEFAULT 0,
    affiliate_ctr         NUMERIC(8,6),
    affiliate_ctor        NUMERIC(8,6),
    affiliate_gmv         NUMERIC(12,2) DEFAULT 0,
    new_collab_creators   INTEGER DEFAULT 0,           -- 当日带货新合作达人数

    inhouse_video_cnt     INTEGER DEFAULT 0,           -- 当日自制视频数
    inhouse_impressions   BIGINT DEFAULT 0,
    inhouse_clicks        BIGINT DEFAULT 0,
    inhouse_gmv           NUMERIC(12,2) DEFAULT 0,

    shop_tab_impressions  BIGINT DEFAULT 0,            -- 商品卡曝光
    shop_tab_clicks       BIGINT DEFAULT 0,
    shop_tab_ctr          NUMERIC(8,6),
    shop_tab_ctor         NUMERIC(8,6),
    shop_tab_gmv          NUMERIC(12,2) DEFAULT 0,

    -- GMV Max 广告汇总
    ad_spend              NUMERIC(12,2) DEFAULT 0,
    ad_revenue            NUMERIC(12,2) DEFAULT 0,
    ad_roi                NUMERIC(8,2),
    ad_target_roi         NUMERIC(6,2),                -- 当日设定的 Target ROI
    ad_currency           TEXT DEFAULT 'USD',

    -- 店铺硬伤监控
    stock_status          TEXT DEFAULT 'IN_STOCK',     -- 'IN_STOCK' | 'LOW_STOCK' | 'OUT_OF_STOCK'
    available_stock       INTEGER,                     -- 主力 SKU 可用库存件数
    effective_price       NUMERIC(10,2),               -- 当日折后实际到手价
    promo_tag             TEXT,                        -- 促销/补贴标记
    sps_score             NUMERIC(3,2),                -- 店铺表现分
    return_rate_7d        NUMERIC(6,4),                -- 近 7 天退货率
    op_notes              TEXT,                        -- 运营动作/异常备注

    -- 数据治理字段
    is_frozen             BOOLEAN DEFAULT FALSE,       -- 超过 30 天自动封存
    synced_at             TIMESTAMPTZ DEFAULT NOW(),

    PRIMARY KEY (stat_date, product_key)
);

CREATE INDEX IF NOT EXISTS idx_shop_daily_date ON fact_shop_daily (shop_code, stat_date DESC);

-- 4. 视频日度流水表（按天×视频ID 永久沉淀活跃表现）
CREATE TABLE IF NOT EXISTS fact_video_daily (
    stat_date             DATE NOT NULL,
    video_id              TEXT NOT NULL REFERENCES dim_video(video_id),
    product_key           TEXT NOT NULL REFERENCES dim_shop_product(product_key),
    shop_code             TEXT NOT NULL,

    vv                    BIGINT DEFAULT 0,            -- 视频播放量
    likes                 INTEGER DEFAULT 0,
    comments              INTEGER DEFAULT 0,
    shares                INTEGER DEFAULT 0,
    product_impressions   BIGINT DEFAULT 0,            -- 商品曝光量
    product_clicks        BIGINT DEFAULT 0,            -- 商品点击量
    add_to_carts          INTEGER DEFAULT 0,
    orders                INTEGER DEFAULT 0,
    items_sold            INTEGER DEFAULT 0,
    direct_gmv            NUMERIC(12,2) DEFAULT 0,     -- 视频直接 GMV
    indirect_gmv          NUMERIC(12,2) DEFAULT 0,     -- 视频间接归因 GMV
    gpm                   NUMERIC(10,2),
    ctr                   NUMERIC(8,6),
    ctor                  NUMERIC(8,6),
    finish_rate           NUMERIC(8,6),                -- 完播率
    currency              TEXT DEFAULT 'USD',

    is_frozen             BOOLEAN DEFAULT FALSE,
    synced_at             TIMESTAMPTZ DEFAULT NOW(),

    PRIMARY KEY (stat_date, video_id, product_key)
);

CREATE INDEX IF NOT EXISTS idx_video_daily_product_date ON fact_video_daily (product_key, stat_date DESC);
CREATE INDEX IF NOT EXISTS idx_video_daily_video ON fact_video_daily (video_id, stat_date DESC);

-- 5. GMV Max 广告素材日度流水表（穿透黑盒的核心表）
CREATE TABLE IF NOT EXISTS fact_gmvmax_creative_daily (
    stat_date             DATE NOT NULL,
    product_key           TEXT NOT NULL REFERENCES dim_shop_product(product_key),
    campaign_id           TEXT NOT NULL DEFAULT 'DEFAULT',
    video_id              TEXT NOT NULL,               -- 商品卡填 'PRODUCT_CARD'，视频填真实 Video ID
    shop_code             TEXT NOT NULL,

    creative_type         TEXT,                        -- 'VIDEO' | 'PRODUCT_CARD' | 'LIVE'
    explore_status        TEXT,                        -- '探索中' | '已探索'
    perf_status           TEXT,                        -- '表现稳定' | '衰退' | '学习中'

    cost                  NUMERIC(12,2) DEFAULT 0,
    orders                INTEGER DEFAULT 0,
    cost_per_order        NUMERIC(10,2),
    gross_revenue         NUMERIC(12,2) DEFAULT 0,
    roi                   NUMERIC(8,2),
    ad_impressions        BIGINT DEFAULT 0,
    ad_clicks             BIGINT DEFAULT 0,
    ad_ctr                NUMERIC(8,6),
    ad_cvr                NUMERIC(8,6),

    -- 视频留存漏斗
    v2s_rate              NUMERIC(8,6),
    v6s_rate              NUMERIC(8,6),
    v25_rate              NUMERIC(8,6),
    v50_rate              NUMERIC(8,6),
    v75_rate              NUMERIC(8,6),
    v100_rate             NUMERIC(8,6),
    currency              TEXT DEFAULT 'USD',

    is_frozen             BOOLEAN DEFAULT FALSE,
    synced_at             TIMESTAMPTZ DEFAULT NOW(),

    PRIMARY KEY (stat_date, product_key, campaign_id, video_id)
);

CREATE INDEX IF NOT EXISTS idx_gmvmax_daily_date ON fact_gmvmax_creative_daily (product_key, stat_date DESC);
CREATE INDEX IF NOT EXISTS idx_gmvmax_daily_video ON fact_gmvmax_creative_daily (video_id, stat_date DESC);

-- 6. GMV Max 操作变更日志表（排查人为调价/改预算）
CREATE TABLE IF NOT EXISTS fact_gmvmax_change_log (
    change_id             BIGSERIAL PRIMARY KEY,
    changed_at            TIMESTAMPTZ NOT NULL,
    product_key           TEXT NOT NULL REFERENCES dim_shop_product(product_key),
    campaign_id           TEXT,
    change_type           TEXT NOT NULL,               -- 'TARGET_ROI' | 'BUDGET' | 'EXCLUDE_VIDEO' | 'RESTART' | 'PRICE_CHANGE'
    old_value             TEXT,
    new_value             TEXT,
    operator              TEXT,
    reason                TEXT
);

CREATE INDEX IF NOT EXISTS idx_gmvmax_changelog_time ON fact_gmvmax_change_log (product_key, changed_at DESC);

-- 视图 1：4 类广告素材自动打标视图（Scale / Fatigue / Rising / Bleeder）
CREATE OR REPLACE VIEW v_creative_action_signals AS
WITH recent_7d AS (
    SELECT
        c.product_key,
        c.video_id,
        MAX(c.creative_type) AS creative_type,
        SUM(c.cost) AS cost_7d,
        SUM(c.gross_revenue) AS rev_7d,
        SUM(c.orders) AS orders_7d,
        SUM(c.ad_impressions) AS impr_7d,
        SUM(c.ad_clicks) AS clicks_7d,
        CASE WHEN SUM(c.cost) > 0 THEN ROUND(SUM(c.gross_revenue) / SUM(c.cost), 2) ELSE 0 END AS roi_7d,
        CASE WHEN SUM(c.ad_impressions) > 0 THEN ROUND(SUM(c.ad_clicks)::NUMERIC / SUM(c.ad_impressions), 4) ELSE 0 END AS ctr_7d,
        CASE WHEN SUM(c.ad_clicks) > 0 THEN ROUND(SUM(c.orders)::NUMERIC / SUM(c.ad_clicks), 4) ELSE 0 END AS cvr_7d,
        AVG(c.v2s_rate) AS avg_v2s_7d
    FROM fact_gmvmax_creative_daily c
    WHERE c.stat_date >= CURRENT_DATE - INTERVAL '7 days'
    GROUP BY c.product_key, c.video_id
),
prev_7d AS (
    SELECT
        product_key,
        video_id,
        SUM(cost) AS cost_prev7d,
        SUM(ad_impressions) AS impr_prev7d,
        CASE WHEN SUM(cost) > 0 THEN ROUND(SUM(gross_revenue) / SUM(cost), 2) ELSE 0 END AS roi_prev7d
    FROM fact_gmvmax_creative_daily
    WHERE stat_date >= CURRENT_DATE - INTERVAL '14 days'
      AND stat_date < CURRENT_DATE - INTERVAL '7 days'
    GROUP BY product_key, video_id
)
SELECT
    r.product_key,
    r.video_id,
    v.creator_name,
    v.posted_at,
    r.creative_type,
    r.cost_7d,
    r.rev_7d,
    r.orders_7d,
    r.roi_7d,
    r.impr_7d,
    r.clicks_7d,
    r.ctr_7d,
    r.cvr_7d,
    ROUND(r.avg_v2s_7d::NUMERIC, 4) AS avg_v2s_7d,
    p.cost_prev7d,
    p.roi_prev7d,
    CASE
        WHEN (r.cost_7d >= 15 AND r.orders_7d = 0)
          OR (r.clicks_7d >= 200 AND r.cvr_7d < 0.0015)
            THEN 'BLEEDER_毒素材待剔除'
        WHEN COALESCE(p.cost_prev7d, 0) >= 50
         AND (r.impr_7d < COALESCE(p.impr_prev7d, 0) * 0.65 OR r.roi_7d < sp.breakeven_roi)
            THEN 'FATIGUE_主力衰减预警'
        WHEN v.posted_at >= CURRENT_DATE - INTERVAL '14 days'
         AND r.orders_7d >= 2 AND r.roi_7d >= sp.breakeven_roi AND r.cost_7d < 50
            THEN 'RISING_潜力新星待加推'
        WHEN r.cost_7d >= 50 AND r.roi_7d >= sp.target_roi_floor
            THEN 'SCALE_主力印钞机'
        ELSE 'NORMAL_常规观察'
    END AS signal_tag
FROM recent_7d r
JOIN dim_shop_product sp ON r.product_key = sp.product_key
LEFT JOIN prev_7d p ON r.product_key = p.product_key AND r.video_id = p.video_id
LEFT JOIN dim_video v ON r.video_id = v.video_id;

-- 视图 2：周度自动聚合视图（回填钉钉 AI 表格周复盘表）
CREATE OR REPLACE VIEW v_shop_weekly_rollup AS
SELECT
    DATE_TRUNC('week', stat_date)::DATE AS week_start,
    product_key,
    shop_code,
    COUNT(*) AS recorded_days,
    SUM(total_gmv) AS total_gmv,
    SUM(total_gmv_usd) AS total_gmv_usd,
    SUM(total_orders) AS total_orders,
    SUM(add_to_carts) AS add_to_carts,
    SUM(affiliate_video_cnt) AS new_affiliate_videos,
    SUM(affiliate_impressions) AS affiliate_impressions,
    CASE WHEN SUM(affiliate_video_cnt) > 0
         THEN ROUND(SUM(affiliate_impressions)::NUMERIC / SUM(affiliate_video_cnt), 0)
         ELSE 0 END AS impr_per_new_video,
    SUM(inhouse_video_cnt) AS new_inhouse_videos,
    SUM(new_collab_creators) AS new_collab_creators,
    SUM(shop_tab_impressions) AS shop_tab_impressions,
    SUM(ad_spend) AS ad_spend,
    SUM(ad_revenue) AS ad_revenue,
    CASE WHEN SUM(ad_spend) > 0 THEN ROUND(SUM(ad_revenue) / SUM(ad_spend), 2) ELSE 0 END AS blended_ad_roi,
    CASE WHEN SUM(total_gmv_usd) > 0 THEN ROUND(SUM(ad_spend) / SUM(total_gmv_usd), 4) ELSE 0 END AS true_tacos,
    COUNT(*) FILTER (WHERE total_orders = 0 AND ad_spend > 0) AS zero_order_burn_days,
    COUNT(*) FILTER (WHERE stock_status = 'OUT_OF_STOCK') AS out_of_stock_days
FROM fact_shop_daily
GROUP BY DATE_TRUNC('week', stat_date)::DATE, product_key, shop_code
ORDER BY week_start DESC, product_key;
