# 开发与验证

最低系统：macOS 13。使用 Xcode Command Line Tools（clang、Swift），Python 3.9 或更新版本；构建同时生成 arm64 和 x86_64。

```sh
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
./fetch-sparkle.sh  # 首次下载；已有 work/vendor/Sparkle 时跳过
.venv/bin/python work/package.py --app-only
```

产物为 `build/Pebble Wallpaper.app`。不传 `--app-only` 则同时生成 DMG 到 `outputs/`。构建使用本地 ad hoc 签名；正式 Sparkle 更新签名另外使用钥匙串账号 `app.painted-pebble.wallpaper`，不应提交私钥。

`package.py` 会编译两个架构、验证签名，并启动 `--verify`：检查离线渲染、桌面按钮、背景与颜色、4K 和手机导出，以及 WebKit 故障回调后的状态恢复、取消导航、重试上限与手动恢复。还会验证静态模式停止动画计时、恢复动态时保留旋转开关状态，以及静态模式导出。故障回调由测试注入，不会结束其他应用的 WebKit 进程。

自动更新端到端测试（仅使用独立测试应用标识、临时签名密钥和 localhost feed，不更改正式发布）：

```sh
.venv/bin/python work/update_loopback_test.py --install-mode settings
.venv/bin/python work/update_loopback_test.py --install-mode idle
```

前者验证设置窗口打开时推迟安装，关闭后继续；后者验证直接安装。测试以磁盘 Build 变更和新应用进程启动作为通过条件。运行期间会短暂显示测试壁纸/设置窗口。

菜单栏图标由 `work/PebbleMenuIcon.m` 中的 `PebbleMenuBarIcon()` 绘制。渲染恢复由 `work/PebbleAppRendering.m` 的 `recoverRenderer:error:` 处理。生产版后台发现更新后，通过桌宠气泡或弹窗征求用户同意。更新就绪后会等设置窗口关闭且桌宠空闲再安装，避免重启打断交互。


独立回归套件不会修改系统壁纸，可在运行完整 AppKit 构建自检前运行：

```sh
python3 work/run_checks.py
```

石头记录格式为 `schemaVersion: 1`，兼容无版本的旧记录，新增 yaw/pitch 姿态。首次迁移或过滤坏数据前，在本地偏好 `PebbleDataBackupBeforeSchema1` 保留原始收藏和历史。收藏读取当前渲染快照，并按形状、材质、颜色和脸孔去重。

原生深色背景固定保存在 `~/Library/Application Support/Pebble Wallpaper/Desktop Backgrounds/`，不再依赖应用包路径。恢复逻辑记录每块屏幕的原图与接管 URL；用户外部修改优先，断开的屏幕和恢复失败的原图记录保留待处理。静态 PNG 的手机导出从已保存的 4K 图片排版，不依赖隐藏动态画面。

`--verify` 还会检查导出菜单的屏幕标识、指定屏幕重新抛/上一颗、静态 PNG 的各手机尺寸、失败指令的反馈以及普通页面重载后的最新设置与石头。当前本机仅单屏，多屏选择与断连边界由独立模拟标识测试覆盖，尚未进行实体双屏断接验收。完整渲染检查包含高清图片处理，构建超时上限为 60 秒。


设置背景由 `work/PebbleSettingsSurface.m` 管理。使用 macOS 26 SDK 构建时，通过可用性判断和弱链接，在 macOS 26 或更新系统使用 `NSGlassEffectView` Regular；macOS 13–15 或旧 SDK 构建使用 `NSVisualEffectView` 毛玻璃。单一材质承托整个设置窗口，alpha 保持 1，设置卡片以 90% 不透明度保证可读性。「减少透明度」开启时，材质内容下的实色衬底显示，并动态响应系统设置变化。

仅设置预览（不接管系统壁纸或启动更新检查）：`"build/Pebble Wallpaper.app/Contents/MacOS/Pebble" --preview-settings`。可追加 `--preview-light`、`--preview-dark`、`--preview-frosted` 或 `--preview-solid` 检查不同样式；这些覆盖只在预览/截图模式生效。`--shoot` 的视图缓存截图用于布局检查，玻璃折射和背景模糊仍需实屏验证。


关于页更新日志：维护 `work/changelog.json`，每次发布新增版本、整数 Build、ISO 日期和简短摘要，并保留既有记录。`package.py` 会验证当前版本/Build 有对应日志，按整数 Build 倒序打包不晚于当前构建的最近三条到 `Resources/changelog.json`；不会在启动时联网抓取日志。「查看全部」沿用 GitHub Releases 历史页。隔离更新测试构建允许没有对应正式版日志。

运行 `python3 work/test_changelog.py` 验证版本排序、三条上限、当前版本匹配及异常记录拒绝。布局可用 `--shoot <输出路径> 4 --preview-frosted --preview-light` 或 `--preview-dark` 检查；`--preview-settings --preview-about` 可直接打开关于页实屏预览。应用本身再次限制展示三条，长摘要随窗口宽度换行。


应用入口与生命周期在 `work/Pebble.m`。功能按 `work/PebbleApp*.m` 分类，共享属性与方法契约在 `work/PebbleAppInternal.h`，各 category 共用同一个应用实例。小宇宙检测与累计在 `work/PebbleAppCosmos.m`，石头证页面在 `work/PebbleAppPass.m`。新增行为放在所属模块。


P2 渲染构建：`work/renderer_build.py` 负责离线组装；自有 JavaScript、样式和页面片段位于 `work/renderer/bridge.js`、`wallpaper.css`、`body.html`，颜色表位于 `colors.json`。`patches.json` 是按名称标识的上游适配补丁，每个锚点必须且只能出现一次；`upstream.json` 固定 `original.js` / `original.html` 的 SHA256，并声明原生调用所需的 JS API。任何文件指纹、补丁、材质字典或 API 不匹配都会拒绝构建，不会继续打包不完整的渲染页面。

更新上游时，应先保留并检查差异，逐条适配命名补丁，核查材质字典和 `bridge.js` 使用的上游接口（如 `Mg`）；审查完成后再更新指纹。不能只刷新 SHA256 绕过校验。运行 `python3 work/test_renderer_build.py`、既有状态/壁纸策略/日志测试和完整 `package.py --app-only` 回归后才能发布。当前仍使用固定版本的上游压缩代码，适配层将这个依赖集中在一个有明确校验的边界内，不承诺任意上游版本可直接替换。

兼容性测试覆盖上游漂移、锚点缺失或重复、补丁重名、材质字典部分匹配、原生 API 丢失、不安全脚本和模板缺失。


石头桌宠：入口为「状态栏 → 桌宠」或「设置 → 桌宠」，默认关闭。`work/PebblePet.m` 管理透明、不激活应用的浮动面板、基于 alpha 的鼠标穿透、点击反馈、拖拽、右键菜单和待机动作；`PebblePetPhysics.m` 管理受限速度、重力、碰撞和位置恢复；`PebbleAppPet.m` 负责设置、菜单、当前屏幕石头同步与原生回归。透明的 640px 图在正面附近的多个方位中选择轮廓较完整且不藏到背面的视角，不改变石头本身的长宽比例；天生细长的石头仍会保留形状。图像来自 `renderer/bridge.js` 的 `renderPebblePet`。着色器和颜料图集留在壁纸页里，直到桌宠关闭或页面重载，避免每换一颗都重新编译；`pebbleReleasePet` 会释放它们。桌宠自身不持有 WebView。渲染不会修改壁纸石头或历史。

开启后可点击弹跳，拖住移动、松手轻抛；右键可同步所在屏幕的当前石头、改变大小、收回右下角或收起。安静模式关闭自主跳动，仍支持拖拽。保存屏幕标识和横向相对位置，启动时恢复在可见底边；副屏断开时收回可见屏幕。锁屏、睡眠、会话退出时隐藏窗口并停止 timer；低电量和「减少动态效果」下取消自主运动并降低命中检测频率。石头停稳、角度和形变落到视觉阈值以内时，定时器仍按原频率做命中检测，但不再移动窗口或标记重绘。专注沙漏在静止时约每秒画一次。拖拽和右键菜单期间暂缓更新安装。位置、大小和开关只保存在本机偏好，不上传，不需要辅助功能或输入监控权限。

运行 `python3 work/test_pet.py` 验证重力、碰撞、最终停稳、异常坐标、位置恢复与一万组随机边界。运行 `python3 work/test_alpha_mask.py` 验证桌宠透明蒙版的字节布局、0.08/0.5 阈值和带填充的行距，并打印 640 与 1024 扫描耗时。完整 `package.py --app-only` 另验证透明 PNG、有脸/无脸差异、石头状态不变、非激活窗口、透明区域命中、实际指针样本处理链路（位移、松手和锁屏中断）、暂停隐藏、大小/安静设置和销毁。`--preview-pet` 是仅本地验收用参数：跳过更新检查及系统壁纸写入，渲染完成后隐藏预览壁纸，只显示桌宠。建议用独立 bundle identifier 的预览副本，不修改正式应用偏好；正式应用不开启此参数。


桌宠的原生自检会沿生产指针采样入口验证位移、释放和中断。实际拖拽手感、实体副屏拔插、macOS 13 和 Intel 机型仍需在相应环境验收。双架构构建只验证两个目标架构都能生成。


## 桌宠互动扩展（1.21）

截图的分区参数见 `PebbleSettingsPane`。`--preview-settings --preview-pet-settings` 直达桌宠设置；独立 bundle 副本可以用 `--preview-pet --preview-pet-settings` 同时开启可交互桌宠和对应设置。

横向释放速度至少 280pt/s，且竖向速度不超过横向一半（最低容差180）时进入打水漂。在松手位置建立虚拟水面，随弹跳逐次衰减速度与高度，到达上限、速度不足或屏幕边缘后落定；支持3/5/7次上限。状态机在 `PebblePetPhysics.m`，`PebblePet.m` 将同一真实指针入口接入状态机，碰水时由 `PebblePetEffects.m` 绘制淡涟漪。右键/状态栏/设置提供“打个水漂”入口。系统减少动态效果开启时停止打水漂，并通过气泡解释。锁屏、拖拽中断、收回、改尺寸及屏幕变化会清理动作与效果。

完整构建自检生成 `pet-frame-verification.png` 后，可运行 `python3 work/benchmark_pet_contact.py build/pet-frame-verification.png` 对比缓存前后的实际落点实现。基准核对 74 组姿态的落点，并单独测量缓存命中、建缓存加 3/5/7 次落点的耗时，不计两版共有的 PNG 解码、裁剪与透明度平面初始化。

气泡和涟漪面板不会激活应用。气泡默认鼠标穿透，只有鼠标位于单集、更新或专注按钮的命中区内时才接收点击。原生自检会核对「更新到最新版」在桌宠上方和下方时的文字居中，以及更新操作只触发一次。单集入口仅接受小宇宙 HTTPS 单集地址。高优先级气泡会保留到过期，避免被闲聊或普通交互提前替换。

回归新增：横甩判定、3/5/7次弧线、边缘结束、衰减和最终落定、气泡边界；原生应用验证指针触发水漂、偏好恢复、气泡优先级/关闭/到期、涟漪上限/清理及 Tab 路由。通过测试配置固定石头证编号，布局验证不签发真实编号或写入测试窗口位置。

桌宠金句可用 `python3 work/import_pet_quotes.py --base BASE --table TABLE --view VIEW --field FIELD` 从飞书指定视图导入。命令需要已登录的 lark-cli 用户身份，按页读取指定列，清理空白并去重。默认构建只包含 `work/pet-quotes.json` 中已审核的公开内容。

`work/pet-quotes.local.json` 由 Git 忽略。用 `.venv/bin/python work/package.py --app-only --preview-local-quotes` 生成独立标识的「Pebble Wallpaper Quote Preview.app」。预览没有 Sparkle 配置，使用 `--preview-pet` 启动可避免修改系统壁纸。正式签名前和生成 ZIP 后都会核对公开句库，请在待发布版本对应的源码检出上签名。

## 小宇宙本机计时

「漂浮」累计小宇宙运行期间的前后台时间，包括暂停。「漫游」在 macOS 14.2 或更新版本使用小宇宙进程的 CoreAudio 输出状态，系统睡眠不计入。统计只保存在本机。正常退出、系统睡眠或小宇宙退出时会立即保存，异常退出可能丢失尚未保存的一分钟内增量。

`python3 work/test_cosmos_clock.py` 验证累计、PID 过滤、睡眠唤醒和过期回调。实机验收应分别播放、切后台、暂停、在小宇宙保持暂停时启动其他播放器，再执行系统睡眠和唤醒。石头证显示按分钟或百分之一小时更新，核对短间隔时应读取累计秒数。

## 正式发布

1. 递增 `work/update-release.json` 的版本和 Build，在 `work/changelog.json` 增加同一条记录。运行独立回归、完整构建和 Sparkle 回环。回环覆盖拒绝时不请求 ZIP、批准后恢复自动下载偏好、设置打开时延迟安装和安装后重新启动。
2. 从合并后的提交运行 `package.py` 生成 DMG。将同一构建的 App 交给签名机运行 `python3 work/release_update.py "<App 路径>" "<签名目录>"`。
3. 运行 `python3 work/verify_release.py preflight --signed-dir "<签名目录>" --dmg "<DMG 路径>"`。预检会核验更新签名，并只读挂载 DMG，确认其中的 App 文件和符号链接与签名 ZIP 一致。通过后将三份产物上传到同一草稿，核对资产再发布为 Latest。
4. 运行 `python3 work/verify_release.py published`。它会核验 Latest、公开下载的三个产物、更新签名和两个包内的 App。GitHub CLI 用于读取 Release 元数据。

轮廓缓存按页面共享，不能跨 WebGL 上下文共享纹理。安装 Node.js 18+ 后运行 `python3 work/test_profiles.py`，对比六种石形的轮廓字节、上传次数和淘汰后重建结果。没有 Node 时独立测试跳过，应用构建无需 Node。
