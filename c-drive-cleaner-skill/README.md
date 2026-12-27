# C盘安全清理与迁移规划助手

**先看懂 C 盘，再决定怎么清理。**

一个不乱删文件的 Windows C 盘空间诊断与决策 Skill。

它不是传统意义上的「一键清理工具」，而是一个更安全、更透明的 **C 盘分析、分类、清理与迁移规划助手**。

它会先识别 C 盘内容，把文件分成：

* 可以直接清理的缓存
* 适合迁移到其他盘的用户文件
* 需要先修改软件设置再迁移的应用数据
* 绝对不建议移动或删除的系统文件

然后生成用户可读报告、AI 友好 JSON 和 HTML 可视化报告。只有用户确认后，才继续执行清理或迁移操作。

---

## 这个工具解决什么问题？

很多人的 C 盘越来越满，但又不敢随便删除文件，因为不知道：

* 哪些文件可以删？
* 哪些文件不能动？
* 微信、QQ、浏览器、Docker、WSL 为什么这么占空间？
* 下载、桌面、视频、图片能不能移到 D 盘？
* 系统缓存能不能清理？
* 清理之前能不能先生成报告？

这个工具的核心目标不是「删得越多越好」，而是：

> 先看懂 C 盘，再决定怎么清理和迁移。

---

## 核心特点

### 1. 向导模式，普通用户不用记命令

推荐先使用 `Wizard` 模式：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Wizard
```

它会一步步询问你想做什么：

```text
1. 只看看 C 盘被什么占满
2. 清理安全缓存（只做 DryRun 预览）
3. 把大文件迁移到其他盘（只生成规划）
4. 查找重复大文件
5. 生成完整报告给 AI 分析
```

---

### 2. 先分类识别，不直接删除

默认推荐使用 `Classify` 模式。
它只会分析 C 盘内容并生成报告，不会删除文件，不会移动文件，也不会修改系统。

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Classify
```

运行后会在桌面生成：

```text
c_drive_classified_review_plan.txt
c_drive_classified_review_plan.json
c_drive_report.html
```

---

### 3. 四类风险分级

工具会把 C 盘内容分成四类：

| 分类      | 含义                                              | 处理建议            |
| ------- | ----------------------------------------------- | --------------- |
| 可直接清理   | 临时文件、浏览器缓存、崩溃日志等                                | 先 DryRun 预览，再清理 |
| 适合迁移    | 下载、桌面大文件、图片、视频、压缩包等                             | 复制到其他盘后再删除原文件   |
| 先改设置再迁移 | 微信、QQ、OneDrive、npm、pip、conda 等                  | 先在软件内修改默认路径     |
| 不要动     | Windows、Program Files、System32、WSL/Docker 虚拟磁盘等 | 只提示风险，不生成危险操作   |

---

### 4. 释放空间预估与健康评分

报告会给出：

```text
预计可安全清理
预计可迁移空间
需先改设置再处理的空间
C盘健康评分
推荐处理优先级
```

这能帮助用户判断先处理哪里，而不是盲目删除文件。

---

## 推荐使用流程

### 第一步：运行向导

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Wizard
```

向导中的分析、完整报告、迁移规划和重复文件扫描都不会修改系统。向导中的清理选项只执行 `Clean -DryRun` 预览。

---

### 第二步：直接生成分类报告

如果你不想使用向导，可以直接运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Classify
```

这一步会同时生成 TXT、JSON 和 HTML 报告。

---

### 第三步：查看清理预览

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Clean -DryRun
```

这一步会告诉你准备清理哪些内容，但不会真的删除。

---

### 第四步：确认后正式清理

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Clean
```

建议在确认报告内容无误后再执行。

---

### 第五步：生成迁移规划

如果你想把 C 盘中适合移动的内容迁移到 D 盘，可以运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode PlanMove -TargetDrive D:\
```

它会生成：

```text
c_drive_move_plan.txt
c_drive_safe_move_preview.ps1
```

默认只生成规划，不会自动迁移。

---

## 支持的模式

| 模式              | 作用         | 是否修改系统    |
| --------------- | ---------- | --------- |
| `Wizard`        | 交互式向导入口    | 否，清理只做 DryRun |
| `Classify`      | 分类识别 C 盘内容，并生成 TXT/JSON/HTML 报告 | 否 |
| `Analyze`       | 分析各磁盘容量    | 否         |
| `Report`        | 生成完整空间报告   | 否         |
| `Clean -DryRun` | 预览清理内容     | 否         |
| `Clean`         | 清理低风险缓存    | 是         |
| `PlanMove`      | 生成迁移规划     | 否         |
| `Duplicates`    | 查找重复大文件线索  | 否         |
| `RestorePoint`  | 尝试创建系统还原点  | 是，需要管理员权限 |

---

## 安全原则

这个工具遵循以下原则：

1. 只读模式永远不修改系统。
2. 清理前必须先支持 DryRun 预览。
3. 不删除用户文档、照片、视频和桌面文件。
4. 不移动 Windows、Program Files、System32 等系统目录。
5. 检测到符号链接、Junction、WSL、Docker 虚拟磁盘时默认跳过。
6. 没有权限访问的目录只记录和跳过，不强行访问。
7. 检测到微信、QQ、浏览器、Docker、OneDrive 等程序运行时，只提示用户关闭，不强制结束进程。
8. 长路径只识别和提示，不默认修改注册表。
9. 所有操作都会写入日志，方便复盘和排查问题。
10. 可通过 `protectedUserPaths` 配置保护重要目录，只扫描，不清理、不迁移、不生成删除建议。

---

## 不建议移动或删除的内容

请不要手动移动或删除以下内容：

```text
C:\Windows
C:\Program Files
C:\Program Files (x86)
C:\ProgramData
C:\System Volume Information
C:\Recovery
C:\Windows\System32
C:\Windows\WinSxS
pagefile.sys
hiberfil.sys
swapfile.sys
WSL2 ext4.vhdx
Docker 虚拟磁盘
已安装软件主目录
```

---

## 适合迁移的内容

通常可以考虑迁移的是：

```text
下载目录
桌面大文件
视频素材
图片素材
压缩包
安装包
项目数据集
导出文件
旧资料
微信/QQ 文件，但需要先在软件内修改默认保存路径
```

---

## 常见问题

### 这个工具会不会把系统删坏？

默认不会。推荐首步 `Classify` 只会生成报告，不会删除、不移动、不修改系统。

正式清理时也只处理低风险缓存，并且支持 `-DryRun` 预览。

---

### 为什么不做一键清理？

因为 C 盘清理最重要的不是「删得多」，而是「不能删错」。

这个工具更强调安全、透明、可控。

---

### 微信和 QQ 文件能不能直接移动？

不建议直接剪切。

建议先在微信或 QQ 的设置里修改文件保存路径，然后再迁移旧文件。

---

### Docker 和 WSL 能不能直接移动？

不建议。

WSL 建议使用：

```powershell
wsl --export
wsl --import
```

Docker 建议使用官方迁移方式，或者通过：

```powershell
docker save
docker load
```

处理镜像。

---

### 怎么保护论文、科研数据或重要照片？

可以在 `config/safe_clean_config.json` 中配置：

```json
"protectedUserPaths": [
  "%USERPROFILE%\\Desktop\\论文",
  "%USERPROFILE%\\Documents\\科研数据",
  "C:\\Users\\你的用户名\\Pictures\\重要照片"
]
```

这些路径会被标记为用户保护路径：只扫描，不清理、不迁移、不生成删除建议。

---

## 项目结构

```text
c-drive-cleaner-skill/
├── SKILL.md              # AI Agent 使用说明
├── README.md             # 本文件
├── LICENSE
├── .gitignore
├── config/
│   └── safe_clean_config.json
├── scripts/
│   └── clean_c_drive.ps1
├── examples/
│   └── c_drive_classified_review_plan.example.txt
└── docs/
    ├── engineering-notes.md
    ├── github-publish-guide.md
    └── social-post.md
```

---

## 免责声明

本工具会尽量避免高风险操作，但任何磁盘清理和文件迁移都可能受到系统环境、权限、文件占用、软件设置等因素影响。

请在执行正式清理或迁移前仔细阅读生成的报告。重要文件请提前备份。

本项目默认不建议用户删除系统核心文件，也不建议直接移动已安装软件目录。

---

## License

MIT License — 详见 [LICENSE](LICENSE)
