# Engineering Notes

本文档记录 C盘安全清理与迁移规划助手的工程设计原则。

## 1. 为什么不做一键清理

C 盘清理工具最大的风险不是「清理不够多」，而是「清理错了」。

很多传统清理工具会直接删除缓存、日志甚至误判用户文件。
本项目采用只读优先和用户确认机制，避免在用户不了解风险的情况下执行破坏性操作。

核心原则：

```text
先分析
再分类
先生成报告
再由用户决定是否执行
```

---

## 2. 分阶段架构

本工具分为以下阶段：

1. `Wizard`：交互式入口，帮助普通用户选择下一步；清理选项只执行 DryRun。
2. `Classify`：分类识别，不修改系统，并生成 TXT / JSON / HTML 三种报告。
3. `Analyze`：分析磁盘容量，不修改系统。
4. `Report`：生成完整空间报告，不修改系统。
5. `Clean -DryRun`：预览清理内容，不删除文件。
6. `Clean`：正式清理低风险缓存。
7. `PlanMove`：生成迁移规划，不直接移动。
8. `Duplicates`：识别重复大文件线索，不自动删除。
9. `RestorePoint`：尝试创建系统还原点，需要管理员权限。

`Classify` 的实现应优先构建统一的结构化报告对象，再导出不同格式，避免 TXT、JSON、HTML 三套逻辑各自漂移。

---

## 2.1 v1.5 报告输出

分类识别会在桌面生成：

```text
c_drive_classified_review_plan.txt
c_drive_classified_review_plan.json
c_drive_report.html
```

其中：

* TXT 用于用户直接阅读。
* JSON 用于 AI / Agent 继续分析。
* HTML 用于可视化查看、截图和传播。

报告中包含：

* C盘健康评分。
* 释放空间预估。
* 四类风险分组。
* 应用级迁移或清理指南。
* 长路径和无权限跳过诊断。

---

## 3. 权限处理策略

不是所有模式都需要管理员权限。

只读模式不强制管理员权限，避免造成用户压力。
需要访问系统缓存或创建还原点时，才提示用户使用管理员权限运行。

策略：

| 模式           | 管理员权限            |
| ------------ | ---------------- |
| Wizard       | 不强制，清理只做 DryRun |
| Classify     | 不强制              |
| Analyze      | 不强制              |
| Report       | 不强制，但可能有部分目录无法访问 |
| Clean        | 建议管理员            |
| RestorePoint | 必须管理员            |
| PlanMove     | 不强制              |

无权限访问的目录不会导致脚本终止，而是记录到日志并在报告中提示。

---

## 4. 符号链接和 Junction 处理

Windows 中存在大量 ReparsePoint，包括：

* 符号链接
* Junction
* OneDrive 同步链接
* 开发者手动创建的软链接

如果不跳过这些路径，可能造成重复统计、循环扫描或误迁移。

因此本工具默认跳过 ReparsePoint。

---

## 5. 文件锁定处理

当文件正在被其他程序占用时，复制或删除可能失败。

本工具不会强制关闭用户程序。
它只检测常见进程并提示用户，例如：

* WeChat
* QQ
* Chrome
* Edge
* VSCode
* Docker Desktop
* OneDrive

如果文件被锁定，工具会跳过该文件并记录日志。

---

## 5.1 用户保护路径

用户可在 `config/safe_clean_config.json` 中配置：

```json
"protectedUserPaths": [
  "%USERPROFILE%\\Desktop\\论文",
  "%USERPROFILE%\\Documents\\科研数据"
]
```

这些路径用于保护论文、科研数据、项目资料和重要照片等内容。

规则：

* 正式清理时拒绝清理这些路径。
* 迁移规划中跳过这些路径及其父目录。
* 分类报告中单独列为“用户保护路径”。
* 只扫描，不清理、不迁移、不生成删除建议。

---

## 6. 长路径处理

Windows 中部分路径可能超过 260 字符。

本工具默认只识别和提示长路径，不自动修改注册表。
启用长路径支持属于系统级设置，应该由用户自行决定。

---

## 7. WSL2 和 Docker 处理

WSL2 和 Docker 可能包含大体积虚拟磁盘文件，例如：

```text
ext4.vhdx
docker_data.vhdx
```

这些文件不应直接删除或剪切。

建议方式：

* WSL 使用 `wsl --export` 和 `wsl --import`
* Docker 使用官方迁移方式，或 `docker save` / `docker load`

本工具只识别并提示风险，不直接迁移虚拟磁盘。

---

## 8. 日志策略

所有扫描、跳过、失败、清理动作都应记录到日志。

日志默认保存在：

```text
Desktop\c_drive_cleaner_logs
```

日志用于：

* 用户复盘
* 排查失败原因
* 记录被跳过的无权限目录
* 记录被占用文件
* 记录清理结果

---

## 9. 后续路线

未来可以考虑：

* 增量扫描缓存
* 并行扫描
* 更细粒度的应用缓存识别
* 更安全的迁移执行器
* GUI 图形界面
* 更完整的开发者模式，如 Gradle、Android SDK、Flutter pub cache、node_modules
