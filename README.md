# cfsm-tools

CFSM Agent 与网络质量测试部署工具。

## 部署顺序

1. 先在 CF 后台为新服务器生成专属 CFSM Agent 安装命令。
2. SSH 登录目标服务器，以 root 执行 CFSM Agent 安装命令。
3. 确认 Agent 已生成配置文件 `/etc/config/cf-probe/config.conf`（root/system 安装）或 `~/.cf-probe/config.conf`（普通用户安装）。
4. 执行下面的一键部署命令，选择服务器类型。

## 一键部署

```bash
curl -fsSL https://raw.githubusercontent.com/jiaxinzi1212/cfsm-tools/main/cfsm-quality-deploy.sh | bash
```

也可以通过参数直接选择，适合不支持管道交互输入的 SSH 终端：

- 正常服务器（NQ + TQ）：在命令末尾加 `bash -s -- 2`
- NAT 服务器（IPQuality）：在命令末尾加 `bash -s -- 1`

例如：

```bash
curl -fsSL "https://raw.githubusercontent.com/jiaxinzi1212/cfsm-tools/main/cfsm-quality-deploy.sh?v=2" | CFSM_SERVER_TYPE=2 bash
```

菜单选项：

- `1`：NAT 服务器，安装 NQ IPQuality。
- `2`：正常服务器，安装 NQ + TQ。
- `0`：退出。

## 注意事项

- 必须使用 root 执行。
- 当前部署脚本支持 Debian、Ubuntu 和 Alpine 的依赖安装。
- 必须先安装 CFSM Agent；部署脚本不会替用户注册 Agent。
- 脚本会检查远程安装器的版本标记和 Bash 语法，再执行安装。
- 遇到测试类型不匹配、符号链接或未知 Runner 时会停止，避免覆盖另一种测试配置。
- 正常服务器的预期定时规则由上游安装器提供：NQ 每月 1 日 03:00、TQ 每月 1 日 05:00（Asia/Shanghai）。
- NAT 安装器当前提供 IPQuality 安装和一次测试；不要假定它自动创建了月度定时任务，需以安装器实际输出为准。

## 脚本

- [cfsm-quality-deploy.sh](./cfsm-quality-deploy.sh)
