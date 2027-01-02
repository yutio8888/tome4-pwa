# ToME4 PWA · Open Art

[开始游戏](https://yutio8888.github.io/tome4-pwa/) · [朱墨木刻 B 1.7](https://github.com/yutio8888/tome4-pwa/releases/tag/open-art-woodcut-b-v1.7) · [Open Art 基础包](https://github.com/yutio8888/tome4-pwa/releases/tag/open-art-v1) · [Pages 构建记录](https://github.com/yutio8888/tome4-pwa/actions/workflows/pages.yml)

这是基于 T-Engine4 和 Tales of Maj’Eyal 1.7.6 的非官方网页移植。游戏在浏览器里以 WebAssembly 和 WebGL 2 运行，支持简体中文、键鼠和触屏。在主菜单打开「设置与管理 → 离线与更新」，点击「下载离线包」，显示就绪后可以在同一浏览器离线游玩。可从「操作指南」下载当前部署对应的源码。

默认图块为 **Open Art「朱墨木刻 B 1.7」**。1,848 枚技能图标采用深墨底，包括本体 1,348 枚与扩展、捐赠职业配套 500 枚。本次按技能动作和小尺寸可读性精修 341 枚，移除 189 枚右下圆章，给快捷键留出空间。推离地雷与净化符文各用独立图标，借用技能序号移到面具额头。月光射线从右下射向左上，赞歌和圣诗分别用金色与银蓝色歌者表示。被动强化用书本，暗夜流光用月轮和射线。转化之盒里的物品改用半透明琥珀色底，便于阅读物品名称。网页不包含商业扩展，也不改变解锁条件。

已有角色可以直接读档，无需安装美术插件。已启用原版图形包或旧版木刻插件的玩家，若想使用网页内置图块，请在主菜单「设置与管理 → 扩展管理」停用相应的图形包并重启。离线用户可以在「设置与管理 → 离线与更新」检查更新。

## 游玩和存档

- 桌面端按 **F11** 切换浏览器全屏。按 **F9** 或点击全屏工具栏的「菜单」打开菜单或返回。窗口模式也可按 **Esc**。部分浏览器会优先用 Esc 退出全屏。
- 主菜单打开 **设置与管理 → 网页设置**。进入地图后，按 F9 或点触屏右上角的「菜单」，选「网页设置」。「游戏选项」里也有同名标签页。
- 在这里调节着色器、雾效、亮度、音效、背景音乐和网页全屏。桌面还可调整渲染分辨率和界面大小。手机可在地图内双指缩放。
- 触屏打开「菜单 → 移动端设置 → 快捷栏格数」，可选紧凑（30 格）或密集（36 格）。默认仍是标准布局。屏幕空间不足时会减少同屏格数，已有绑定和总槽位不变。
- 触屏在角色面板的「技能」页点技能名，可以查看技能详情。查看敌人时会按该角色的属性和装备计算说明。在「常规」页点增益、负面状态或已启用的持续技能，也可查看详情。长说明可上下滑动，点窗外返回列表。
- 桌面用方向键或小键盘移动，**Z** 自动探索，**Ctrl + S** 保存游戏，**Ctrl + 逗号** 打开快捷工具。触屏建角时，点上沿的小箭头可以唤起键盘或返回。
- 浏览器可能优先处理 Ctrl+W 等组合键。绑定或使用游戏快捷键时，可用数字 1 左侧的反引号键（`）代替 Ctrl。例如，按住反引号键再按 W，游戏收到的就是 Ctrl+W。
- 切到其他标签页或最小化窗口后，浏览器一旦报告页面隐藏，游戏就会暂停绘制、回合和音频。回到页面后继续运行。若切走时正在打包存档，返回后会接着保存。关闭页面前请等到「已保存」。
- 「存档管理」「扩展管理」「操作指南」在同一菜单中。主菜单还提供「安装游戏」和「离线与更新」。安装和离线选项按当前浏览器的支持情况显示。
- 存档存放在当前浏览器的站点数据中。换域名、换设备或清理浏览器前，请先保存游戏，在「存档管理」中下载角色备份，再到新站的主菜单导入。扩展文件需要另行保留。
- 可以在本机导入自己有权使用的扩展。部分扩展会执行 Lua 代码，请只导入可信文件，并先备份角色。

## 着色器和雾效

在「网页设置 → 着色器」中切换档位。游玩中调整后，请先保存角色并返回主菜单，打开「设置与管理 → 网页设置」，点「重启并应用」。选择保存在当前浏览器。

- **轻量（默认）** 保留水面、树木、法术和低生命提示。雾效宽高减半，长边最多 960 像素，地图、人物与文字仍按原设置绘制。
- **高画质** 增加扭曲、模糊和体积特效。高分屏上若感觉卡顿，先把「雾效」单独调成「轻量」或「关闭」。选择原生分辨率时，休息和自动移动期间会暂时使用轻量雾效。
- **关闭** 使用基础绘制。如果特效异常，可[临时停用着色器启动](https://yutio8888.github.io/tome4-pwa/?shaders=off)。用常规网址打开即可恢复之前的选择。

开启着色器后可调整亮度（60% 至 180%，默认 100%）。网页版支持游戏内置的着色器，扩展自带的其他 GLSL 程序暂不支持。

## 汉化补充

新角色默认启用 [汉化补充 chn-mod 0.3.24](https://github.com/yutio8888/tome4-chn-mod/releases/tag/v0.3.24)。进入游戏后，在「游戏选项 → 汉化」中设置随机首领和神器的中文名称。在主菜单「设置与管理 → 扩展管理」中可以停用或重新启用内置版，重启后生效。

已有角色按建角时的插件清单加载。原先没有启用 `chn-mod` 的角色继续使用基础中文。使用过该插件的角色需要保留可用版本。本地导入的同名插件优先，停用本地版也会跳过内置版。移除本地版后可以恢复内置版。安全模式 `?safe=1` 会跳过所有扩展。

## 使用自己的原版音效

在主菜单点击「设置与管理 → 扩展管理 → 导入本地文件」。从自己拥有的 1.7.6 安装目录选择文件，无需解压。手机可以先把文件复制到本机。

| 想听到的声音 | 要选择的文件 | 重启后开启 |
|---|---|---|
| 战斗、技能、怪物、物品与环境音效 | `game/modules/tome.team` 或 `tome-1.7.6.team` | 音效 |
| 背景音乐（可选） | `game/modules/tome-music.team` 或 `tome-1.7.6-music.team` | 音乐 |

确认导入后点「重启游戏」。音效和音乐默认静音，重启后可在「网页设置」中分别开启。浏览器从游戏本体中只提取能识别的 Ogg 音效，最多 201 个。不会上传文件、保存整份本体或运行包中的脚本。网页不播放通用按钮音，旧版导入的按钮音也保持静音。音效在本机按需解码。未导入、缺失、停用或无法播放的音效由程序合成。移除音效后重启即可恢复合成版本，角色存档不依赖这些文件。

支持 Web Worker 和 AudioWorklet 的浏览器会在独立线程解码和播放背景音乐。首段解码后立即播放，常用采样率下会逐步预存约 4 秒音频。音频不经游戏主线程中转。浏览器缺少支持或禁止启动音频线程时，会使用分段缓冲播放。切换到后台时两种模式都会暂停。

## 源码和资源边界

本镜像从一次独立的源码快照开始。Git 保存引擎、游戏逻辑、地图定义、网页端代码、生成与测试工具和许可说明。原版图片、音乐、音效、字体、玩家数据以及编译产物均不入库。`gfx` 下保留了 Lua、着色器及许可文本。文件名和资源路由供游戏逻辑使用。

- [Open Art v1](https://github.com/yutio8888/tome4-pwa/releases/download/open-art-v1/open-art-v1.tar.gz) 单独发布，提供 3,424 张替代图块和图标、PWA 图标及相应的素材来源与许可。构建时按 SHA-256 核验整个归档，再按[逐文件清单](tools/open-art/asset_manifest.json)核对图块。缓存命中时也会重新检查。
- [琥珀暮野美术包](https://github.com/yutio8888/tome4-pwa/releases/tag/open-art-amber-v1)提供 534 张成品与单独下载的原稿和生成器，使用 GPL-3.0-only。网页按[补充清单](tools/open-art/amber/manifest.json)校验后替换 356 张并新增 178 张，合计 3,602 张 Open Art 图片。[制作与复编说明](tools/open-art/amber/README.md)列出文件来源和对照测试步骤。
- [朱墨木刻 B 1.7 美术包](https://github.com/yutio8888/tome4-pwa/releases/tag/open-art-woodcut-b-v1.7)含 4,280 张 Open Art 图片和 63 张桌面界面图。[构建脚本](web/woodcut.py)核对 3,602 个旧图像键、678 个新增图像键及界面图的清单、尺寸和 SHA-256。原画、生成提示词、矢量来源和复编工具随同一 Release 单独提供。
- [汉化打包脚本](web/translation.py)从独立 Release 取得 GPLv3+ 的汉化补充，核对原包与运行脚本的 SHA-256。游戏包和可下载的源码包均包含 36 份原始 Lua 文件，Git 不保存插件压缩包。
- [资源加载器](web/media.py)从 Debian 的上游源包取得文泉驿微米黑。[界面生成器](web/ui.py)绘制控件和背景，[音效代码](web/effects.js)在浏览器中即时合成音效。网页不附带背景音乐。
- [源码检查](web/tests/source_only.py)从 Git 暂存区读取实际文件内容。[打包脚本](web/pack.py)仅接收允许的源码类型和经检查或生成的资源。[发布脚本](web/public.py)从文件清单生成静态站点及对应源码包。

Open Art v1 的 SHA-256 为 `b7aad98d3da6a17afc57c0603e92c1d424e0e228a2a7ac29fef792f6a6f461a2`。

琥珀暮野 v1 成品的 SHA-256 为 `21204c59a55a7bb899ef543d6c2eb8e0d1e2ff87cb0f51b07bfb1018682c83aa`。

朱墨木刻 B 1.7 成品的 SHA-256 为 `7da8a6ad6452ed3658515de0056e621925bb33a4d4996cfed8edcd5ab6ffc576`。

## 本地构建

在 Linux 上准备 Bash、curl、tar、sha256sum、CMake、Ninja、支持 C11 的本机 `cc`、Python 3.12+ 和 [Emscripten SDK](https://emscripten.org/docs/getting_started/downloads.html) 7.0.5。在已激活 SDK 的终端中，从仓库根目录执行以下命令。

```sh
python3 -m venv build/venv
build/venv/bin/python -m pip install Pillow==13.0.0
env PATH="$PWD/build/venv/bin:$PATH" JOBS=4 ./web/build.sh
python3 -B web/serve.py
```

打开 <http://127.0.0.1:8765/>。首次构建会下载依赖，无需原版游戏安装目录。[依赖脚本](web/deps.sh)和资源加载器记录下载地址及校验值。归档缓存位于 `build/deps/web/archive/`。本仓库的构建和验证目标是 Web，原生平台的工程文件及独立素材制作工具可能需要额外输入。

## 测试和发布

在同一终端中运行以下命令。JavaScript 单元测试还需要 Node.js 22 或更新版本。

```sh
python3 -B web/tests/source_only.py
python3 -B -m unittest discover -s tests/renderer -p 'test_renderer_audit.py'
node --test web/tests/*.test.cjs
python3 -B web/package.py
env PATH="$PWD/build/venv/bin:$PATH" python3 -B web/public.py --pages
env PATH="$PWD/build/venv/bin:$PATH" python3 -B -m unittest discover -s web/tests -p 'test_*.py'
```

安装 Playwright 和对应浏览器后，可用 `node web/tests/addons.cjs firefox --seams` 检查放大后的地图接缝和技能栏上下边缘。将 `firefox` 换成 `chromium` 可在另一款浏览器复测。追加 `--deflate` 可验证压缩的 GFX 包。测试只用临时生成的色块，无需原版素材。

运行 `node web/tests/background.cjs firefox` 检查隐藏时启动、存档、音频和快速恢复。需要 FFmpeg 和可用的音频输出，测试用静音样本。

Linux 下先运行 `node web/tests/smoke.cjs chromium` 建立测试角色，再用 `python3 -B web/tests/background_cpu.py firefox --seconds 30` 在独立的 Xvfb 中切换真实标签页。测试使用系统 Firefox、python-xlib 和 Pillow，检查后台帧数和返回后保存。两项测试也支持 `chromium`。

CPU 测试只在临时配置中将外部 HTTP 和 HTTPS 请求送至拒绝转发的回环服务器，减少新配置下载数据带来的干扰。它统计测试浏览器整个进程树，`percentMachine` 和 `peakMachine` 是相对整机的平均占比和最高一秒占比，`percentOneCore` 和 `peakOneSecond` 以单个逻辑核为基准。回归检查要求隐藏期间游戏帧数不变，且每秒占用低于半个逻辑核。网页只能暂停自身工作，无法给浏览器其他进程设置 CPU 配额。

运行 `node web/tests/addons.cjs chromium --translation` 和 `node web/tests/addons.cjs firefox --translation` 检查内置汉化、同名导入、启停持久化、建角、补充译文、技能列表选择与取消，以及「网页设置」和「汉化」之间的切换。

运行 `node web/tests/web-menu.cjs firefox` 和 `node web/tests/web-menu.cjs chromium --touch` 检查桌面及触屏的原生菜单、画面设置、音效、存档与扩展入口。运行 `node web/tests/touch.cjs chromium` 检查实际角色的保存、返回、扩展只读及重启保护。

用 `node web/tests/shaders.cjs firefox --quality=1` 检查轻量档的渲染和像素。改为 `--quality=0` 或 `--quality=2` 分别检查关闭和高画质，改为 `--touch` 检查触屏设置和临时停用。若本地保留了启用着色器前后的两个发布目录，可运行 `node web/tests/upgrade.cjs firefox 旧目录名 新目录名 --roundtrip --shaders` 验证带光环和天气的存档升级、回退与离线读取。

[GitHub Actions](.github/workflows/pages.yml) 在 `main` 更新时执行检查和构建。首次建库后，先创建资源 Release，将 Pages 来源设为 GitHub Actions，再手动运行一次工作流。部署仅上传 `build/web/public/<版本号>/` 内的静态文件。可在构建日志中核对各文件的 SHA-256。更新资源时，请创建新版本 Release 并在同一源码变更中更新清单和校验值。

## 许可与署名

引擎、游戏和本移植的代码遵循 [GNU GPL v3](COPYING) 及各源文件中的声明。第三方库保留各自许可。请参阅[原作者和贡献者](CREDITS)、[媒体说明](COPYING-MEDIA)、[Open Art 许可](game/modules/tome/data/gfx/open_art/LICENSE.txt)和[素材署名](game/modules/tome/data/gfx/open_art/CREDITS.txt)。Open Art 混合使用 GPL、CC BY、OGA-BY 和 CC0 等许可，具体以逐文件清单为准。[原游戏媒体条款](https://te4.org/license)另行适用。
