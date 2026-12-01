# UID Filter / UID 过滤

作者：泷泽。当前版本：0.3.3。

通过过滤指定包的 `getpriority(PRIO_USER)` 做到规避检测。0.3.0 起支持两种规则来源：

- **手动列表**：对列表内的每个应用隐藏**全部其他应用**的 UID（原有行为）。
- **HMA-OSS 同步**：读取 HMA-OSS 的隐藏列表，只把该应用（caller）配置中要隐藏的目标应用 UID 变为 `ESRCH`，与 HMA-OSS 的判定保持一致。

模块面向 arm64、Android 13+、Zygisk API 5，WebUI 支持中文、英文和乌克兰语。

## Windows 构建

需要 Python 3.10+ 和 Android NDK `27.3.13750724`。默认从 `%LOCALAPPDATA%/Android/Sdk` 查找 SDK；可用 `ANDROID_SDK_ROOT` / `ANDROID_HOME` 指定 SDK，或用 `ANDROID_NDK_HOME` 直接指定 NDK 根目录。

```powershell
git clone <本仓库>
Set-Location hide_priority_by_seccomp
python tools/uid-seccomp-module/build.py --module-only
```

只构建模块，无需 Java、Gradle 或额外的 Python 包。构建会生成：

- `build/0.3.3/cq-uid-seccomp-0.3.3.zip`
- `build/0.3.3/cq-uid-seccomp-0.3.3.zip.sha256`

Zygisk API 5 头文件已随源码提供，构建时会校验其固定 SHA-256。

可用 `--output <目录>` 指定输出目录，或用 `--config <文件>` 指定默认的手动配置。配置首行为 `enabled=1` 或 `enabled=0`，随后每行一个完整包名。活动配置中还包含由 WebUI 管理的 `listener=0/1` 行（0=无监听器静态模式，1=companion 监听器模式）。

## 无监听器模式（默认）

0.3.3 起默认使用**无监听器模式**：把目标 UID 的 `getpriority` 直接合并为 `ESRCH` 静态规则，不再安装带 `SECCOMP_FILTER_FLAG_NEW_LISTENER` 的过滤器，因此应用之后再调用 `seccomp(..., NEW_LISTENER)` 不会返回 `EBUSY`。这可以消除 Duck Detector 一类“seccomp 干扰证据”的检测项。

WebUI“规则来源”卡片上的“无监听器模式”开关可以随时切换：

- 开（默认）：静态 `ESRCH`，无 listener；
- 关：恢复旧的 companion/user-notification 路径，用于排查兼容性。

切换后模块会重启当前规则涉及的应用。静态模式仍会保留应用自身 seccomp 策略的拒绝/TRAP 优先级，子进程也会继承过滤器；代价是不再动态评估应用之后自行安装的 seccomp 策略。

## 安装与配置

使用兼容的模块管理器和 Zygisk 提供程序安装 ZIP，重启后打开模块 WebUI。

WebUI 顶部的“规则来源”可以切换；旁边的“诊断”按钮会显示 HMA-OSS 路径、同步工具和最近错误，切换失败时优先查看它。

规则来源：

- **手动列表**：添加/移除包名，保存并应用。列表内的应用看不到其他应用。
- **HMA-OSS 同步**：从 HMA-OSS 配置生成规则。可查看同步状态、调用方与目标数量、配置路径、预设缓存状态，并可“立即同步”。点击调用方可查看具体隐藏的目标包名。

切换来源或保存时，只会强制停止规则发生变化的应用；应用数据不会清除。重新打开应用后新规则生效。

切换失败时，面板会在“规则来源”按钮下方显示原因；“诊断”按钮会列出找到的 HMA-OSS 目录、预设缓存、`sync-tool` 可执行状态、缓存的包列表数量、锁与最近错误。也可以在终端运行：

```sh
su -c 'sh /data/adb/modules/cq_uid_seccomp/control.sh diag'
```

## HMA-OSS 同步如何工作

同步由模块内的静态工具 `sync-tool` 完成：

1. 查找最新的 `/data/misc/hide_my_applist_*/config.json`（兼容旧的 `/data/system/` 位置）。
2. 读取同目录的 `preset_cache_v2.json`（旧版 `preset_cache.json` 也可），获取扫描型预设成员和 GMS 连接列表。
3. 优先读取 `/data/system/packages.list`（包名、UID、安装来源），不再依赖 `pm`；不可用时枚举 `/data/user/0/*` 的应用数据目录，用目录属主还原 UID；最后才回退到 `pm`/`cmd`。系统应用标记在文本来源下为近似值，面板会提示。
4. 按 HMA-OSS 的判定顺序为每个 caller 计算隐藏目标：`extraAppList` / `extraOppositeAppList` → 模板 → 预设 → 白名单 / 系统应用例外，并处理 Play Store/GMS 例外。
5. 生成 `caller|appId,...` 形式的活动配置，供 Zygisk 模块在应用启动时安装 seccomp 规则。
6. 同时生成 `/data/adb/cq_uid_seccomp/lkm-rules`，每行 `callerAppId targetAppId`（target 可为 `*`）。该文件只含应用 ID，不含包名、HMA 预设或 AGPL 数据，供 GPL-2.0-only 的 fgetpriority LKM 通过它的 `fgpctl` 独立读取。切换回手动列表时该文件会被清空，手动规则仍由 Zygisk 路径处理。

规则按“应用 ID”保存，Zygisk 模块会结合 caller 所在的用户计算最终 UID，因此工作资料中的同一应用也能正确匹配。

`service.sh` 在开机后启动 `watcher.sh`，每 20 秒检查 HMA-OSS 配置、预设缓存以及 `/data/system/packages.list` / `packages.xml` 的时间戳；变化时自动重新同步（仅当来源为 HMA-OSS），以覆盖应用安装/卸载导致的应用 ID 变化。

### 已知边界

- 只同步 HMA-OSS 的隐藏列表语义，不复制 HMA-OSS 的 PackageManager 等 hook；仍需安装 HMA-OSS 才能获得完整隐藏效果。
- 模块只处理普通应用 UID（10000–19999）。系统 UID 目标会被跳过，并在同步状态中计数。
- 部分 root 环境中 `pm` 不可用；此时包列表来自 `packages.list` 或应用数据目录，系统应用标记为近似值（白名单模式可能多隐藏少量系统应用），面板会提示。
- 预设分两部分：内置精确包名清单 + HMA-OSS 导出的扫描缓存。没有预设缓存时会提示，并仅使用内置清单。
- 内置预设清单、`packagesShouldNotHide` 与 GMS 例外名单取自 HMA-OSS 提交 `9094d7db`（2026-11-18）；HMA-OSS 更新这些清单后需要同步更新模块。
- 预设精确清单来自 HMA-OSS（AGPL-3.0），作为数据内嵌；见 `third_party/hma_oss_presets/`。
- 正在运行的应用不会实时获得新规则；同步后模块会停止规则变化的应用。

## 源码

- `tools/uid-seccomp-module/module.cpp`、`filter.h`、`policy.h`、`rule_parse.h`：原生模块。
- `tools/uid-seccomp-module/broker.cpp`、`notification.h`、`fork_events.h`：通知处理及子进程规则继承。
- `tools/uid-seccomp-module/sync/`：静态 `sync-tool`（HMA-OSS 判定与配置生成）。
- `tools/uid-seccomp-module/panel/`：安装、配置脚本及 WebUI 资源。
- `tools/uid-seccomp-module/build.py`：编译与 ZIP 打包。
- `third_party/zygisk/`：原始头文件、许可声明和来源校验信息。
- `third_party/local_cxa/`：本地析构回调实现，改编自 [5ec1cff/local_cxa_atexit_finalize_impl](https://github.com/5ec1cff/local_cxa_atexit_finalize_impl)。
- `third_party/hma_oss_presets/`：HMA-OSS 预设包名数据及 AGPL-3.0 许可声明。

项目沿用 [Apache-2.0 许可证](LICENSE)；第三方代码保留其原始许可声明，本地析构实现的许可和署名同时收录在安装包的 `legal/` 目录。HMA-OSS 预设数据按 AGPL-3.0 收录，同样位于 `legal/`。