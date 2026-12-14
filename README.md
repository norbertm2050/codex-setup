# codex-setup

[![Setup](https://github.com/norbertm2050/codex-setup/actions/workflows/test.yml/badge.svg)](https://github.com/norbertm2050/codex-setup/actions/workflows/test.yml)

在 Bash 或 Zsh 下用日常账号执行。首次安装和以后更新都用这一行。建议先阅读 [install.sh](install.sh)，命令会下载并执行 main 分支当前的脚本。

```sh
( command -v curl >/dev/null || (admin=sudo; [ "$(id -u)" != 0 ] || admin=; $admin apt-get update && $admin apt-get install -y curl ca-certificates) ) && ( set -o pipefail; curl -fsSL --retry 3 https://raw.githubusercontent.com/norbertm2050/codex-setup/main/install.sh | bash ) && . "$HOME/.local/share/codex-setup/activate.sh"
```

**默认开启 YOLO**。交互终端里的 `codex`、`agy` 和 `claude` 会跳过权限确认，Codex 同时关闭自身沙箱。三个工具都能执行当前用户有权执行的命令，包括修改、删除文件。仅在可信且隔离的环境下使用。停止本地 app-server daemon 可能中断正在使用它的客户端。

- 临时使用常规模式可运行 `command codex`、`command agy` 或 `command claude`。别名只影响交互式 shell，其他程序直接启动的 Codex 不继承别名。
- 想关闭 YOLO 或从一开始就不开启，把命令中的 `| bash` 换成 `| CODEX_YOLO=0 bash`。这个开关同时控制三个 CLI，会取消带跳过权限参数的对应别名。下次不带变量重跑会恢复默认。
- 安装成功后，最后的 `&& .` 在当前终端切换到刚安装工具的 Node.js LTS，刷新命令缓存，加载别名和补全，并核对实际执行的 `codex --version`。保留这一段即可立即生效，无需重新打开终端。已运行的 Codex 进程需退出后重新启动。首次登录可运行 `codex-auth login`。脚本不登录、不切换账号，也不发起模型请求。

## 工具与容器

| 命令 | 安装来源 | 默认交互参数 |
| --- | --- | --- |
| `codex` | `@openai/codex` | `--dangerously-bypass-approvals-and-sandbox` |
| `agy` | [Google Antigravity CLI](https://antigravity.google/cli) 官方预编译包 | `--dangerously-skip-permissions` |
| `claude` | [Claude Code](https://code.claude.com/docs/en/setup) 的 `@anthropic-ai/claude-code` | `--dangerously-skip-permissions` |
| `agy-auth` | [@fikrilal/agy-auth](https://github.com/fikrilal/agy-auth) | 账号管理，无 YOLO 参数 |
| `codex-auth`、`codexresume` | npm 和 GitHub Releases | 账号管理和会话恢复 |

检测到 Docker、Podman、Kubernetes 标记或非空的 `container` 环境变量时，交互式 `claude` 别名会附带 `IS_SANDBOX=1`。变量只传给该命令及其子进程，不写入全局环境。它不会创建沙箱或隔离挂载目录。非交互式容器脚本不会自动展开这些别名。

首次登录可运行 `agy-auth login` 或启动 `claude` 按提示登录。版本和参数检查不验证账号是否可用。

## 自动选源与 Docker

脚本启动后默认用 curl 绕过环境代理，向 Cloudflare 的 `/cdn-cgi/trace` 发起一次 HTTPS 请求（最多 5 秒），只显示出口地区代码。服务端会看到出口 IP。透明代理、TUN、容器网关仍可能影响结果。手动指定模式可跳过地区查询。

| CODEX_NETWORK | Node.js 和四个 npm 包分别尝试的顺序 |
| --- | --- |
| `auto`（默认） | CN 用 cn 顺序，其他地区或查询失败用 global 顺序 |
| `cn` | npmmirror 直连 → 官方直连 → 官方经代理 |
| `global` | 官方直连 → npmmirror 直连 → 官方经代理 |
| `proxy` | 仅用已导出的代理访问官方源 |

GitHub 上的 nvm 和 codexresume 文件先直连，再走代理。proxy 模式直接走代理。没有代理环境变量时跳过代理线路。支持已导出的 https_proxy、all_proxy 或 http_proxy 及大写形式。代理尝试会忽略 NO_PROXY。不会修改用户的 npm、Git 或系统代理配置。npmmirror 是第三方源，可能存在同步延迟。

日志中 mirror、direct、proxy 分别代表镜像直连、官方直连和官方经代理。npm 查询超时 15 秒，安装时单次请求超时设置为 120 秒，安装期间每 10 秒提示一次已用时间。单个步骤可能包含多次请求。npm 和 nvm 复用各自的本地缓存。

脚本自身的下载沿用当前 curl 环境，apt 沿用系统配置。已装 curl 的大陆容器如果地区判断有误，可用下面的命令指定镜像优先。容器以 root 运行时配置写到 /root，挂载的宿主机目录也可能被 YOLO 命令修改。

```sh
( set -o pipefail; curl -fsSL --retry 3 https://raw.githubusercontent.com/norbertm2050/codex-setup/main/install.sh | CODEX_NETWORK=cn bash ) && . "$HOME/.local/share/codex-setup/activate.sh"
```

## 每次执行会做什么

1. Ubuntu / Debian 用 apt 补齐 curl、CA 证书、编译工具、Vim、xz、tar、gzip。仅缺包时更新 apt 索引，保留现有系统包版本。macOS 使用系统工具，无需 Homebrew。
2. 检查 [nvm](https://github.com/nvm-sh/nvm) 最新发布版，安装最新 Node.js LTS 官方二进制和随附的 npm，将默认版本设为 `lts/*`。保留其他 Node 版本。切换大版本时不会迁移其他全局 npm 包。
3. 在目标 Node 下对照 npm latest，按需安装或更新 [Codex CLI](https://github.com/openai/codex)、[codex-auth](https://github.com/loongphy/codex-auth)、agy-auth 和 Claude Code。其他方式安装的副本会保留。
4. 查询 Google 官方发布清单，版本相同则跳过。下载 agy 后校验 SHA-512 和版本，再替换 `~/.local/bin/agy`。Google 下载先直连再用代理，`CODEX_NETWORK=proxy` 时只使用代理。
5. 调用 [codexresume-bin](https://github.com/norbertm2050/codexresume-bin) 的上游安装器校验 SHA-256，安装到 `~/.local/bin` 并配置补全。首次接管会重新安装一次，后续检查发布标签、本地摘要和可执行性。
6. 通过 Codex CLI 关闭并复查 `daemon_auto_start`，执行 `codex app-server daemon stop`。默认配置位于 `~/.codex/config.toml`，尊重已有的 CODEX_HOME。
7. 给 Bash 启动文件和已安装的 Zsh 追加加载语句，重复运行跳过相同语句。脚本管理的初始化文件与版本记录在 `~/.local/share/codex-setup/`。验证命令版本、功能开关和初始化脚本语法，错误时以非零状态退出，修复后可重跑。

## 适用范围与排查

- 支持 x86_64 和 ARM64，推荐近期 Ubuntu、Debian 或 macOS。其他 glibc Linux 需预装 Bash、curl、CA 证书、tar、gzip、xz 和 sha256sum。需要能访问 GitHub、Node.js 和 npm。仅在缺少系统依赖时需要管理员权限。
- 如果原来有自定义 alias、Node 管理器或 PATH，可用 `type -a codex codex-auth codexresume agy agy-auth claude` 检查实际命令。已有启动文件中的旧配置不会被删除。
- 在仓库目录运行 `bash test.sh` 可用临时 HOME 测试首次安装、重复执行和关闭 YOLO。测试会联网，Linux 上仍可能安装系统依赖。GitHub Actions 在 Ubuntu 和 macOS 上运行同样的测试。

### GitHub 连接异常

版本查询先访问 GitHub API，失败时只读取 Releases 跳转地址。GitHub 文件和版本查询在代理失败后会重试一次，若 all_proxy 是 SOCKS5，还会用 socks5h 让代理解析域名。日志中对应 retry 和 socks。不会关闭 TLS 校验。

如果 codexresume 仍无法下载，脚本会继续配置守护进程和终端别名，最后以非零状态退出并标明未完成项。网络恢复后重跑同一条命令即可。

如果 GitHub Releases 直连经常超时，已有代理的机器可只让 GitHub 走代理，Node.js 和 npm 仍自动选源。codexresume-bin 只下载预编译包和校验文件，不需要 Cargo。每个文件单次传输上限 60 秒，重试和换线路会另计时间。

```sh
( set -o pipefail; curl -fsSL --retry 3 https://raw.githubusercontent.com/norbertm2050/codex-setup/main/install.sh | CODEX_GITHUB=proxy bash ) && . "$HOME/.local/share/codex-setup/activate.sh"
```
