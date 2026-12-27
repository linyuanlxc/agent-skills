# GitHub 发布指南

本文档说明如何将本项目上传到 GitHub，以及发布时建议填写的内容。

---

## 1. 创建仓库

1. 登录 [GitHub](https://github.com)
2. 点击 **New repository**
3. 仓库名建议：`c-drive-cleaner-skill`
4. 简介建议：

```text
一个不乱删文件的 Windows C 盘安全清理与迁移规划 Skill：先分类识别 C 盘内容，再生成用户确认报告，最后再决定是否清理或迁移。
```

5. 选择 **Public**
6. 不要勾选「Initialize with README」（本地已有完整文件）
7. 点击 **Create repository**

---

## 2. 上传文件

在项目根目录执行：

```powershell
cd f:\projects\c-drive-cleaner-skill

git init
git add .
git commit -m "Initial release: C盘安全清理与迁移规划助手 v1.4"

git branch -M main
git remote add origin https://github.com/你的用户名/c-drive-cleaner-skill.git
git push -u origin main
```

---

## 3. 设置 Topics

在仓库页面点击 **About** 旁的齿轮，添加 Topics：

```text
windows
powershell
disk-cleanup
c-drive
skill
ai-agent
windows-tool
storage-management
```

---

## 4. 发布 Release

1. 进入仓库 **Releases** → **Create a new release**
2. Tag：`v1.4.0`
3. Title：`v1.4.0 - 安全分类与迁移规划`
4. 说明中强调：

```text
推荐首步运行 Classify 模式，只生成报告，不修改系统：

powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Classify
```

---

## 5. 提醒用户先看 README

README 应作为项目首页，重点说明：

* 这个工具解决什么问题
* 为什么安全
* 推荐流程：Classify → DryRun → Clean / PlanMove
* 免责声明

---

## 6. Fork 与贡献

他人 fork 后，推荐先阅读：

* `README.md` — 用户使用说明
* `SKILL.md` — AI Agent 调用规范
* `docs/engineering-notes.md` — 技术设计

如需修改清理规则，优先编辑 `config/safe_clean_config.json`，而不是直接改脚本逻辑。
