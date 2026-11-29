# TikTok Shop 店铺运营 & GMV Max 诊断 Skill

一套面向 TikTok Shop 卖家（英区/美区多站点）的 AI Agent Skill 与云端数据沉淀方案，基于 **Supabase PostgreSQL（永久明细库）+ 钉钉 AI 表格（轻量汇总与动作看板）+ GitHub（跨设备 Skill 同步）** 构建。

## 目录结构

```text
tiktok-shop-ops-analyst/
├── README.md                                     # 本说明文档
├── .env.example                                  # 环境变量模板（勿提交真实 .env）
├── .gitignore                                    # 忽略密钥与本地数据文件
├── sql/
│   └── init_supabase.sql                         # Supabase 6张表 + 2个自动化诊断视图 DDL
└── skills/
    └── tiktok-shop-ops-analyst/
        └── SKILL.md                              # 核心分析方法论、字段映射与执行规范
```

## 在新电脑上 3 步启用

### 第 1 步：拉取仓库并安装 Skill
```bash
git clone https://github.com/ashely2kaly-alt/tiktok-shop-ops-analyst.git
cd tiktok-shop-ops-analyst

# 安装到 Antigravity 全局 Skill 目录
mkdir -p ~/.gemini/config/skills
cp -R skills/tiktok-shop-ops-analyst ~/.gemini/config/skills/

# 如使用通用 .agents / Claude Code / Codex，也可同步复制一份
mkdir -p ~/.agents/skills
cp -R skills/tiktok-shop-ops-analyst ~/.agents/skills/
```

### 第 2 步：初始化 Supabase 数据库（仅首次执行一次）
1. 登录 [Supabase](https://supabase.com/) 创建免费项目；
2. 打开左侧 **SQL Editor**，粘贴运行 `sql/init_supabase.sql`。

### 第 3 步：配置本机环境变量
```bash
cp .env.example .env
# 编辑 .env 填入你自己的 SUPABASE_DB_URL（不要推送到 GitHub）
```

## 后续同步更新
当主电脑修改并推送了新版 `SKILL.md` 或脚本后，其他电脑只需执行：
```bash
git pull && cp -R skills/tiktok-shop-ops-analyst ~/.gemini/config/skills/
```
