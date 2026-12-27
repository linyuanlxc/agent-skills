# 宣传文案

可用于小红书、GitHub 项目介绍、社区分享。

---

## 中文版

我做了一个不乱删文件的 C 盘清理 Skill。

它不是一键清理工具，而是先帮你看懂 C 盘：

哪些是缓存，可以清理；
哪些是下载、桌面、视频，可以迁移；
哪些像微信、QQ、OneDrive，需要先改设置；
哪些像 Windows、Program Files、Docker、WSL，绝对不能乱动。

它默认先生成报告，不删除、不移动、不修改系统。
确认后，才继续清理或迁移。

适合 C 盘快满了，但又不敢乱删文件的人。

推荐首步：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Classify
```

---

## 英文版

A safety-first Windows C drive cleanup and migration planning skill.

It does not blindly delete files. Instead, it:

1. Classifies what's on your C drive
2. Generates a readable report
3. Lets you decide what to clean or move

Default first step (read-only, no changes):

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Classify
```

Perfect for anyone whose C drive is full but afraid of deleting the wrong thing.
