# codex-setup

[![Setup](https://github.com/norbertm2050/codex-setup/actions/workflows/test.yml/badge.svg)](https://github.com/norbertm2050/codex-setup/actions/workflows/test.yml)

在 Bash 或 Zsh 下用日常账号执行。首次安装和以后更新都用这一行。建议先阅读 [install.sh](install.sh)，命令会下载并执行 main 分支当前的脚本。

```sh
( command -v curl >/dev/null || (sudo apt-get update && sudo apt-get install -y curl ca-certificates) ) && ( set -o pipefail; curl -fsSL --retry 3 https://raw.githubusercontent.com/norbertm2050/codex-setup/main/install.sh | bash )
```

**默认开启 YOLO**。交互终端里的 `codex` 会跳过审批和沙箱，能直接执行当前用户有权执行的命令，包括修改、删除文件。仅在可信且隔离的环境下使用。停止本地 app-server daemon 可能中断正在使用它的客户端。

- 临时使用常规模式可运行 `command codex`。别名只影响交互式 shell，其他程序直接启动的 Codex 不继承别名。
- 想关闭 YOLO 或从一开始就不开启，把命令末尾的 `| bash` 换成 `| CODEX_YOLO=0 bash`。会取消含有上述绕过参数的 codex 别名。下次不带变量重跑会恢复默认。
- 安装成功后新开终端以加载环境和补全。首次登录可运行 `codex-auth login`。脚本不登录、不切换账号，也不发起模型请求。

## 每次执行会做什么

1. Ubuntu / Debian 用 apt 补齐 curl、CA 证书、编译工具、Vim、xz、tar、gzip。仅缺包时更新 apt 索引，保留现有系统包版本。macOS 使用系统工具，无需 Homebrew。
2. 检查 [nvm](https://github.com/nvm-sh/nvm) 最新发布版，安装最新 Node.js LTS 官方二进制和随附的 npm，将默认版本设为 `lts/*`。保留其他 Node 版本。切换大版本时不会迁移其他全局 npm 包。
3. 在目标 Node 下对照 npm latest，按需安装或更新 [Codex CLI](https://github.com/openai/codex) 和 [codex-auth](https://github.com/loongphy/codex-auth)。其他方式安装的副本会保留。
4. 调用 [codexresume-bin](https://github.com/norbertm2050/codexresume-bin) 的上游安装器校验 SHA-256，安装到 `~/.local/bin` 并配置补全。首次接管会重新安装一次，后续检查发布标签、本地摘要和可执行性。
5. 通过 Codex CLI 关闭并复查 `daemon_auto_start`，执行 `codex app-server daemon stop`。默认配置位于 `~/.codex/config.toml`，尊重已有的 CODEX_HOME。
6. 给 Bash 启动文件和已安装的 Zsh 追加加载语句，重复运行跳过相同语句。脚本管理的初始化文件与版本记录在 `~/.local/share/codex-setup/`。验证命令版本、功能开关和初始化脚本语法，错误时以非零状态退出，修复后可重跑。

## 适用范围与排查

- 支持 x86_64 和 ARM64，推荐近期 Ubuntu、Debian 或 macOS。其他 glibc Linux 需预装 Bash、curl、CA 证书、tar、gzip、xz 和 sha256sum。需要能访问 GitHub、Node.js 和 npm。仅在缺少系统依赖时需要管理员权限。
- 如果原来有自定义 alias、Node 管理器或 PATH，新开终端后用 `type -a codex codex-auth codexresume` 检查实际命令。已有启动文件中的旧配置不会被删除。
- 在仓库目录运行 `bash test.sh` 可用临时 HOME 测试首次安装、重复执行和关闭 YOLO。测试会联网，Linux 上仍可能安装系统依赖。GitHub Actions 在 Ubuntu 和 macOS 上运行同样的测试。
