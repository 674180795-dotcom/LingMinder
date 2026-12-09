# 灵提醒 · LingMinder 0.4.2

原生 macOS 个人版，功能基准为本机 DeskMinder 2.0.9。界面默认简体中文，通用设置可切换 English。应用使用独立 Bundle ID `local.ling99.LingMinder`，没有导入 DeskMinder 的数据。

## 0.4.2 体积与内存优化实验

应用包使用原生多分辨率图标，源码包保留原始图稿，构建脚本用 macOS 系统工具生成运行资源。后台只缓存活动计时，历史窗口打开时读取记录，CLI 分页直接查询 SQLite。现有数据库和设置可直接使用，应用包仍支持 Apple silicon 上的 macOS 14 及以上版本。实测数据及验收范围见 [VERIFICATION.md](VERIFICATION.md)。

## 0.4.1 跨桌面置顶与启动入口

解压应用包，将「灵提醒」放入「应用程序」后从启动台打开。运行时程序坞与菜单栏都会显示图标。再按一次程序坞图标或从启动台打开会唤出浮窗。

浮窗默认在同一显示器的各个桌面以及其他应用的原生全屏空间中显示。希望全屏时隐藏时，可在设置中开启「全屏时隐藏浮窗」。开启「所有桌面常驻」时，空闲后也保留加号，靠近时才展开时间条。升级后继续使用原来的提醒、历史和浮窗位置。

## 0.4.0 浮窗拖动与命令行

浮窗可沿桌面可用区域的四边移动，可见控件能贴到菜单栏下缘。外接显示器断开时暂用主屏，重新连接后按已保存的位置恢复。拖动现有浮窗一次即可保存新版的位置坐标。

### Agent CLI

命令行随应用包提供。把下列路径中的 `/Applications` 换成实际安装目录。应用退出后，命令会在当前 macOS 登录会话中后台启动应用。

```sh
'/Applications/灵提醒.app/Contents/MacOS/lingminder-cli' --help
'/Applications/灵提醒.app/Contents/MacOS/lingminder-cli' create --kind task --title "复核文档" --in 15

# 已将 ~/.local/bin 加入 PATH 时，可建立别名命令
mkdir -p ~/.local/bin
ln -s '/Applications/灵提醒.app/Contents/MacOS/lingminder-cli' ~/.local/bin/lingminder
```

```text
lingminder create [--kind reminder|task] [--title TEXT] (--in MINUTES | --at HH:mm)
lingminder list [--scope active|history|all] [--kind reminder|task] [--limit N] [--offset N]
lingminder get ID
lingminder extend ID --by MINUTES
lingminder snooze ID --in MINUTES
lingminder complete ID
lingminder cancel ID
```

`create` 默认创建提醒。分钟支持 1–999，`--at` 使用本机时区中下一次出现的 24 小时时刻。活动项目可以加时、完成或取消，已到期项目可以稍后提醒。

业务命令成功时在 stdout 输出一行 JSON 并返回 0。单条结果使用 `item`，包含 `id`、`kind`、`title`、`state`、`createdAt`、`deadline`、`durationSeconds`，有结束时间时也包含 `completedAt`。日期为 UTC ISO 8601。列表使用 `items`，还有下一页时附带 `nextOffset`。默认每页 50 条活动项目，按到期时间升序，历史和全部按创建时间降序，`--limit` 支持 1–200。

失败时 stderr 返回一行 `{"apiVersion":1,"error":{"code":"...","message":"..."}}`。退出码 2 表示参数无效，3 表示条目不存在或当前状态不支持操作，4 表示应用或协议不可用，5 表示没有收到有效回执，1 表示存储或结果生成出错。遇到 `unknown_outcome` 时，先用 `get` 或 `list` 核对状态再决定是否重试。成功响应表示本地变更已保存。通知和 Apple 提醒事项同步沿用应用设置。

## 0.3.1 悬浮窗点击范围修复

鼠标只在可见加号、时间条、圆环和取消角标内被浮窗接收；上下透明留白、圆角外侧、控件间隙和动画画布留白会放行点击，避免挡住旁边应用的关闭按钮。靠近加号的展开距离从 60 点收紧为 12 点，并随尺寸缩放。从控件开始拖动后仍保持鼠标捕获，直到松开。

## 0.3.0 界面更新

设置采用侧栏导航与分组内容，浮窗使用低染色原生 HUD 材质、细边缘高光；历史与全屏提醒统一字体和间距。设置期间浮窗持续显示，尺寸旁显示实时比例。遵循系统降低透明度、提高对比度及减少动态效果设置。当前构建采用 macOS 15.5 SDK 的原生材质，不包含 macOS 26 的 Liquid Glass API；设计依据与兼容范围见 [DESIGN.md](DESIGN.md)。

## 运行

开发构建可直接打开 `build/灵提醒.app`。点击浮窗加号创建提醒：点击后输入分钟或 `HH:mm`，标题可留空，回车提交。鼠标靠近加号时出现紧凑时间条，拖动右侧三条线设置 1–99 分钟；每次新的拖拽从 1 分钟开始，直接输入支持 1–999 分钟。具体时刻表示下一次出现的时刻，因此可以跨午夜。

点击时钟／勾选图标，或用 ↑ ↓ 切换提醒与任务。Tab 在时长和标题间切换，Escape 取消。活动圆环点击打开 +1/+5/+10/+15/+20/+30 分钟竖向菜单，右上角叉号取消；历史中可任意分钟加时和明确完成。系统菜单里的 ⌘N 创建、⌘, 打开设置、⇧⌘H 打开历史，仅在本应用激活时生效；设置里的六组全局快捷键初始未绑定。

浮窗左键按住加号、圆环或胶囊内空白处移动，位置会保存；编辑时可从胶囊内空白、上下边缘和操作图标移动，输入框中部保留拖动选字；进入编辑时取得系统键盘焦点，提交与闲置收拢不做位移动画；右键统一打开设置、历史、桌面常驻和退出。开启常驻时闲置也保留加号。设置窗口打开期间，浮窗和加号保持可见，尺寸变化即时预览；关闭设置恢复原来的隐藏规则。菜单栏左键唤出浮窗，右键打开菜单。全屏提醒可完成、关闭、稍后 1／5／7／10／15／30 分钟；关闭与 10 秒自动关闭结束该次提醒并进入历史，不提前完成 Apple 提醒事项。

喜欢的持续滴答在「设置 → 专注」启用。滴答、心跳、双耳节拍、放松音乐均在计时运行期间单实例循环，多个项目共享一份背景声音。默认关闭背景音。原版素材已随个人版打包，运行无需原应用。

## 构建与测试

需要 Apple silicon Mac 与 Command Line Tools，脚本固定使用 `/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk`。在本机终端构建时，`iconutil` 和 `afconvert` 需要访问 macOS 的图标和音频转换服务。

```sh
./Scripts/build.sh
./Scripts/test.sh
# 生成隔离的原生浮窗验证 App。运行后查看 /private/tmp/LingMinder-hit-qa/results.json
./Scripts/test-widget.sh
python3 Scripts/test-cli.py
./Scripts/test-audio.sh
# 播放并监测滴答 10 分钟（自动停止）
./Scripts/audit-ticking.sh
```

构建使用 SwiftUI + AppKit、SQLite、AVFoundation、UserNotifications、EventKit、ServiceManagement 和 Carbon，不依赖第三方包。构建产物是 arm64，目标 macOS 14+；目前真机环境为 macOS 15.8.1。个人构建使用 ad-hoc 签名，更新时退出并替换应用。

音频文件包含在 `Resources/Audio`，逐项 SHA-256 与格式记录在 `Resources/AudioManifest.json`。`Scripts/extract-audio.swift` 可从本机 DeskMinder 2.0.9 重新提取个人使用参考素材；已有资源的构建不再读取原应用。App 图标使用你提供的第二张彩色图；状态栏使用最新提供的透明底图，并按系统深浅色自动显示。

## 数据与系统联动

数据：`~/Library/Application Support/LingMinder/items.sqlite`（SQLite WAL）。设置：应用独立 UserDefaults 域。写入失败会显示错误，读取损坏数据会报告故障，不会自动覆盖数据库。开发测试可通过 `LINGMINDER_DATA` 指定隔离数据目录。

Apple 提醒事项仅在你启用同步并授予系统权限后写入；使用名为「灵提醒」的列表和已保存的 Apple ID，不导入其他新项目。到期只是通知，完成由你操作或已绑定 Apple 条目的完成状态触发。系统同步失败不会移除本地计时，重开且同步启用时再次核对。

开机启动使用系统 `SMAppService`，若系统要求确认请在系统设置的登录项中处理。普通系统通知使用系统授权；未授权且项目到期时，应用会显示全屏提醒并提示权限状态。系统通知横幅受 macOS 限制，10 秒自动关闭控制应用自己的模糊提醒。

## 验收状态

详见 `VERIFICATION.md` 和 `FEATURES.md`。源文件提供了各项功能，未验证的系统权限／外接显示器场景不会标为通过。
