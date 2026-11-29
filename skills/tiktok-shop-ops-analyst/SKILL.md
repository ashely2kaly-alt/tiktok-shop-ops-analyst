---
name: tiktok-shop-ops-analyst
description: TikTok Shop 店铺运营全链路复盘、GMV Max 广告黑盒诊断、跨设备云端数据沉淀（Supabase PostgreSQL）与钉钉 AI 表格自动回填。Use when 用户需要拉取或导入 TikTok Shop 后台与 Ads Manager 数据、排查 GMV/曝光/消耗下滑原因、识别高点击低转化毒素材或衰减爆款、执行日/周/月度经营复盘，或将清洗后的汇总指标与待办工单同步回钉钉 AI 表格。
metadata:
  version: "1.0.0"
  category: ecommerce-analytics
  storage: supabase-postgresql
  collaboration: dingtalk-aitable
---

# TikTok Shop 店铺运营与 GMV Max 诊断 Skill

## 一、核心架构（铁三角：跨设备、零本机占用、永久沉淀）

解决 TikTok Shop 后台历史细粒度数据 90–180 天过期消失、单店万级视频/千级广告素材难以在电子表格维护、以及换设备无法调取的问题：

```text
TikTok Shop Seller Center & Ads Manager (GMV Max)
   │  (浏览器只读拉数 / API & MCP / 导出CSV)
   ▼
清洗与语义列映射层（防错位 / 币种统一 / 主键去重）
   │  (T-7 ~ T-1 滚动 UPSERT，超30天自动冷封存)
   ▼
Supabase PostgreSQL（云端永久全量明细库，网页 Table Editor 可随时点开筛选导出）
   │  (SQL 预计算 + 4类素材自动打标，0.2秒输出核心信号)
   ▼
AI 5 层因果诊断引擎（本 Skill SOP）
   │  (回填轻量汇总 + 可执行动作工单)
   ▼
钉钉 AI 表格（日大盘 / 周月复盘 / Action Board）
```

### 数据沉淀与采集铁律
1. **唯一事实源 = 日粒度明细**：只采集日度流水入 Supabase，周报与月报一律由 SQL 聚合生成，不重复堆叠多套周期文件。
2. **滚动回刷 + 历史封存**：
   - 每天增量采集 **最近 7 天（`T-7 ~ T-1`）** 数据并按主键 `UPSERT`，自动吸收 GMV Max 归因延迟与退款修正；
   - 距今超过 **30 天** 的数据自动标记 `is_frozen = true`，后续任务禁止覆盖已封存历史月，确保跨年同比永不丢失。
3. **活跃池降噪采集**：
   - 广告素材只采当日 `cost > 0 OR ad_impressions > 0` 的活跃素材（日均约 50–150 条）；
   - 视频明细只采 **发布 ≤ 14 天的新视频** + **昨日 `vv >= 500 OR orders > 0 OR direct_gmv > 0`** 的活跃视频（日均约 200–500 条）。
4. **服务端算账原则**：严禁将数千行原始表直接塞进大模型上下文做加减乘除；所有汇总、环比、漏斗归因与素材打标必须在 Supabase PostgreSQL 中通过 SQL 完成，Agent 只读取浓缩后的信号结果做因果分析。

---

## 二、Supabase 数据库结构

完整建表脚本见本仓库 [sql/init_supabase.sql](../sql/init_supabase.sql)，包含 **6 张核心表 + 2 个自动化分析视图**：

| 对象名 | 类型 | 作用 |
| :--- | :--- | :--- |
| `dim_shop_product` | 维表 | 店铺与主链接/SKU 配置（站点、币种、保本 ROI 红线、钉钉选项 ID） |
| `dim_video` | 维表 | 视频静态信息（1 万+视频只存 1 份，含达人、发布时间、钩子标签、是否自制） |
| `fact_shop_daily` | 事实表 | 店铺/主链接日度大盘 + 硬伤监控（库存状态、到手价、目标 ROI、SPS、退货率） |
| `fact_video_daily` | 事实表 | 视频日度流水（`(stat_date, video_id, product_key)` 主键） |
| `fact_gmvmax_creative_daily` | 事实表 | GMV Max 素材日度流水（含 `2s/6s/25%..100%` 完播率、拆分 `explore_status`/`perf_status`） |
| `fact_gmvmax_change_log` | 日志表 | GMV Max 操作日志（Target ROI/预算/剔除素材/调价时间戳） |
| `v_creative_action_signals` | 视图 | 自动将千级素材浓缩打标为 `SCALE` / `FATIGUE` / `RISING` / `BLEEDER` 4 类信号 |
| `v_shop_weekly_rollup` | 视图 | 按周自动聚合店铺与广告指标，直接供回填钉钉周复盘表 |

---

## 三、异构列名映射与数据清洗门禁（防错位 / 防脏数据）

任何从 TikTok 后台导出或抓取的 CSV/Excel，**禁止按列下标硬塞**，必须按语义列名对齐后写入 Supabase，再按精确 `fieldId` 回填钉钉 AI 表格：

| 后台原始列名（TikTok Export） | Supabase 目标列 | 钉钉 AI 表格「运营记录」字段 | 清洗规则 |
| :--- | :--- | :--- | :--- |
| `Cost` | `fact_gmvmax_creative_daily.cost` | `投放` | 去除货币符号，保留 2 位小数 |
| `Gross revenue` | `fact_gmvmax_creative_daily.gross_revenue` | `广告收入` | 强制记录 `Currency`，不得与 `£` 混算 |
| `ROI` | `fact_gmvmax_creative_daily.roi` | `广告ROI` | 优先用 `SUM(gross_revenue)/SUM(cost)` 重算 |
| `Status`（若导出拆为 2 列） | `explore_status` + `perf_status` | — | 兼容「已探索 / 表现稳定」双列结构，杜绝整排错位 |
| `Product Impressions` | `fact_video_daily.product_impressions` | `达人视频曝光` | 转 BIGINT，自动过滤国家/商品摘要冗余列 |
| `Product Clicks` | `fact_video_daily.product_clicks` | `达人视频点击` | 必须为整数，拦截小数误填（如 `3.95`） |
| `Click-through rate (Video)` | `fact_video_daily.ctr` | `达人CTR` | 统一转为小数（`4.50%` → `0.0450`），`> 1.0` 直接拦截 |
| `Click-to-order rate (Video)` | `fact_video_daily.ctor` | `达人CTOR` | 统一转为小数，`> 1.0` 直接拦截 |
| `2-second ad video view rate` | `fact_gmvmax_creative_daily.v2s_rate` | — | 统一转为小数，评估视频前 2 秒钩子留存 |

### 入库前 4 条硬性校验（Data Hygiene Gates）
1. **主键防重**：按 `(stat_date, product_key)` / `(stat_date, video_id)` 执行 `ON CONFLICT DO UPDATE`，彻底杜绝同一日期重复录入。
2. **币种强制隔离**：英区店铺成交（`GBP`）与广告账户（`USD`）入库时必须记录 `fx_rate_to_usd` 并生成 `total_gmv_usd`，**禁止直接用 USD 广告收入除以 GBP 总 GMV 算广告占比**。
3. **数值边界拦截**：若 `ctr > 1`、`ctor > 1` 或整数点击列出现小数点，立即中止该行写入并抛出异常报告。
4. **冷封存保护**：执行 `UPSERT` 时自动附加 `WHERE is_frozen = FALSE`，严禁覆盖 30 天前的历史封存月。

---

## 四、5 层标准化复盘诊断法（Diagnostic Playbook）

每次复盘店铺/链接 GMV 涨跌时，严格按以下 5 层顺序在 Supabase 跑 SQL 取证，**禁止跳过第 1 层直接谈素材或出价**：

### 第 1 层：硬伤排雷（先排除底层截流）
查 `fact_shop_daily` 拐点前后 7 天是否存在：
1. `stock_status = 'OUT_OF_STOCK'` 或主力 SKU 断货；
2. `sps_score` 下滑、`return_rate_7d` 飙升或后台 AHR 违规扣分；
3. `effective_price` 涨价或 `promo_tag`（平台补贴券 / Flash Deal）到期消失。

### 第 2 层：时间轴对齐 + 渠道 × 漏斗乘法归因
* 切分对比窗口：**基线期** vs **拐点期** vs **当前期**。
* 拆分四大载体（联盟视频 / 品牌自制视频 / 商品卡 / 广告归因 vs 自然增量）的 GMV 变动贡献。
* 执行乘法漏斗归因，量化主跌因子：
  `GMV = 曝光 × CTR × 加购率 × 支付CVR × 客单价(AOV)`

### 第 3 层：GMV Max 黑盒因果诊断（分离「出价杠杆」与「素材杠杆」）
叠加 `fact_gmvmax_change_log` 排查人为调价/重置学习期的影响，并按下表区分「消耗下降」的真实病根：

| 诊断象限 | 核心特征 | 唯一正确处方 |
| :--- | :--- | :--- |
| **高 ROI 缩量** | 消耗与曝光骤降，但 `ad_roi >= target_roi_floor`、CTR/CTOR 稳健或反升 | 大促 CPM 上涨或 Target ROI 卡太紧 → **小步下调 Target ROI 10%–15% 测 3 天抢量** |
| **低 ROI 缩量** | 消耗、曝光、ROI 同步下跌，且 `zero_order_burn_days`（空烧日）增多 | 优质素材池枯竭 → **严禁盲目加预算！先剔毒素材 + 补高转化新素材** |
| **泛流量陷阱** | CTR 异常飙升（如 > 8%），但 CTOR 暴跌（< 0.1%）、加购不涨 | 猎奇钩子吸来非精准流量污染模型 → **立刻查出具体 `video_id` 并在 GMV Max 中 Exclude** |

### 第 4 层：达人 & 内容供给质量穿透
核查 **「视频数量没降但曝光崩盘」** 的结构问题：
* `impr_per_new_video`（单条新视频均曝光）与零播/低播率（`< 500 VV` 占比）；
* Top 5 视频曝光集中度（是否老爆款衰退后无接棒者）；
* `new_collab_creators`（新合作达人增速）与 `inhouse_video_cnt`（自制保底素材是否断更）。

### 第 5 层：输出可执行工单（P0 / P1 / P2）
复盘报告末尾必须附带精确到 ID 和数值的动作清单：
* **P0 立即止血**：待补货 SKU、待从 GMV Max 剔除的 `BLEEDER` `video_id` 列表、Target ROI 调整幅度；
* **P1 素材与达人换血**：拆解 `SCALE` 与 `RISING` 视频的 `v2s_rate` / 钩子规律，输出下周 Brief 修改点与自制补拍计划；
* **P2 3–7 天观测线**：明确下次复盘的验收阈值（如零单日归零、日均消耗回升至目标水位）。

---

## 五、日 / 周 / 月运行节奏与钉钉 AI 表格回填规范

钉钉 AI 表格只承载**决策层数据**（不堆砌万级原始明细），固定维护 3 张表：

1. **每日自动任务**：拉取 `T-7 ~ T-1` 活跃数据 → 清洗并 `UPSERT` 进 Supabase → 自动回填昨日店铺大盘到钉钉「运营记录」→ 查询 `v_creative_action_signals` 输出新毒素材/零单空烧/断货提醒。
2. **每周一自动复盘**：查询 `v_shop_weekly_rollup` 与 `v_creative_action_signals` 执行 5 层诊断 → 回填钉钉「周/月复盘汇总表」与「运营动作表（Action Board）」。
3. **每月 1 号自动月结与封存**：将 30 天前的历史月标记 `is_frozen = TRUE`，可选导出上月完整 Excel 归档备份至钉盘，输出月度结构复盘。

---

## 六、安全与执行边界

1. **后台只读原则**：通过浏览器自动化（`ego-browser`）或官方 API/MCP 访问 TikTok Shop Seller Center / Ads Manager 时，默认**仅执行只读拉数与报表导出**；登录、验证码、二步验证由用户本人完成，禁止私自改动线上价格、预算、ROI 出价或提现设置。
2. **凭据脱敏**：Supabase `DATABASE_URL` / `SERVICE_ROLE_KEY` 仅保存在本地 `.env` 或环境变量中，严禁写入 GitHub 仓库、Markdown 报告或聊天输出。
3. **写前确认**：向钉钉 AI 表格批量写入或新建子表前，需确认目标 Base/Table ID 并执行写后读回核验。
