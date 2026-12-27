# Agent Skills

个人使用的 Agent Skills 集合。本仓库根目录直接对应 `~/.agents/skills`，各 skill 以独立子目录安装。

## 内容与来源

- `code`：个人编码原则。
- `c-drive-cleaner-skill`：C 盘清理，本地文档未记录可验证的上游地址。
- `design-taste-frontend`：安装记录指向 https://github.com/Leonxlnx/taste-skill ，原路径 `skills/taste-skill`。
- `find-skills`：安装记录指向 https://github.com/vercel-labs/skills ，原路径 `skills/find-skills`。
- `lieflat-less-ai-tone`：原 README 指向 https://github.com/larashero3-dotcom/lieflat-less-ai-tone ，保留 shiujan 署名与 CC BY-NC 4.0 许可证。
- 科研集合：来自 https://github.com/K-Dense-AI/scientific-agent-skills ，安装 177 个 skill。来源提交、目录清单及原始 MIT 许可证保存在 `.upstream/scientific-agent-skills/`。

第三方内容归原作者所有，请遵守对应许可证。本地原有 skill 可能经过修改，不保证与上游一致；本仓库不对所有内容统一授权。

## 修改并上传

在安装目录 `~/.agents/skills` 内执行：

```powershell
git status
git add .
git commit -m "Update skills"
git push
```

提交前检查文件清单，不要加入密钥、私人数据或缓存。仅已提交的内容会被推送。

## 在另一台电脑安装

若目标目录不存在，可将本仓库直接克隆到 `~/.agents/skills`；若已有 skill，先备份并合并，避免覆盖。

## 更新

`git pull` 获取本仓库已发布的更新。它不会自动同步原作者的仓库。本仓库尚未配置定时或使用前自动更新。

安装 skill 只安装说明、参考资料和附带脚本，不代表其依赖软件、API 凭据或外部服务已配置。
