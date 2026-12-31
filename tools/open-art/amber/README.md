# 琥珀暮野 · Amber Twilight

这是网页默认 Open Art 的美术补充包。美术以左上方的暖光、青黛色阴影和清晰的像素轮廓为主。地面压低对比，树冠和岩壁用明暗区分地形，出口、门闩和英雄足圈用琥珀金标记。浅水偏青，深水偏蓝。地面避免整齐的高反差格线，方便在 32 像素下看清角色、陷阱和通路。

| 素材 | 替换 | 新增 | 合计 |
| --- | ---: | ---: | ---: |
| 地形、道路、建筑和传送门 | 224 | 133 | 357 |
| 玩家 | 45 | 36 | 81 |
| 对话肖像 | 39 | 9 | 48 |
| 商店 | 30 | 0 | 30 |
| 陷阱 | 18 | 0 | 18 |
| 合计 | 356 | 178 | 534 |

网页构建先核验 3,424 张基础图片，再按 [清单](manifest.json) 覆盖或新增。每个条目记录成品 SHA-256、尺寸、是否完全不透明，以及被替换图片的 SHA-256。原图层尺寸保持不变。128 像素肖像独立于地图角色，特殊入口沿用原有多格布局。浏览器只加载成品。玩家在本机启用原版 GFX 时继续使用所选图包。

## 制作和来源

ToME Open Art contributors 为本套新美术选用 GNU GPL v3 (GPL-3.0-only)，详见根目录 `COPYING`。基础包保留原有的逐文件授权。生成器与图稿独立制作，未取用原版游戏画面、图块、声效或音乐。Codex 协助制作原稿、编译和测试，Gemini 协助检查地图语义，编写地牢、木门、楼梯和传送门的绘制程序。

- [美术发布页](https://github.com/yutio8888/tome4-pwa/releases/tag/open-art-amber-v1)提供 `open-art-amber-v1.tar.gz` 成品、`open-art-amber-v1-sources.tar.gz` 可编辑源文件和 `SHA256SUMS`。常规网页构建只使用成品。原稿单独发行，不进入 Git 或离线包。
- 29 张原稿由 Codex 内置图像生成工具制作。`sheets/` 下 17 组包含原稿、提示词及套内参考图的相对路径。[英雄](heroes/README.md)、[互补外观](companions/README.md)、[对话肖像](portraits/README.md) 分别包含 5、3、4 张原稿和对应提示词。从保存的 PNG 复编可重现设计，重新输入提示词会得到不同图像。
- `field.mjs`、`paths.mjs`、`rivers.mjs` 和 `dungeon.mjs` 等离线绘制地表、水面与建筑。`ink.mjs` 及 `../base_items/pixels.mjs` 负责分格、采样、调色和像素描边。`gates.mjs` 区分通行方向、封印状态和旋转图层。

## 离线复编

将美术源文件压缩包解到空目录，在解压根目录执行以下命令。只需要 Node.js、ImageMagick 7 的 `magick` 和 Python 3。验证环境为 Node.js 26.15.1、ImageMagick 7.1.2-38 Q16-HDRI 和 Python 3.14.10。PNG 和压缩库版本会影响字节校验值。

```fish
sha256sum --check --quiet SOURCES.sha256
node tools/open-art/amber/compile.mjs
python3 -B tools/open-art/amber/release.py
sha256sum build/deps/web/archive/open-art-amber-v1.tar.gz
```

编译结果写入 `build/web/art-qa/compiled`。打包脚本默认核对已批准的清单。修改并验收美术后才使用 `--pin` 更新清单，随后以 `--sources build/web/art-qa/open-art-amber-v1-sources.tar.gz` 另存可编辑源文件。公开更新须使用新版本名、下载地址和校验值。单独的角色预览脚本还需要原基础包中的对照图片。

## 游戏内核对

网页端 `game/modules/tome/data/gfx/open_art/amber.lua` 按相邻角点选择草地，按邻格选择道路形状。它只缓存绘制用的对象，角色用原有路径存档。地形与角色外观不消耗游戏随机数。不同职业和性别的形象按现有角色信息选择，缺图时保留原有外观。对话肖像按种族和性别匹配。

在网页源码仓库中用两个仅含 Open Art 的本机静态站点运行下面的对照测试。需要 Playwright 和相应浏览器。脚本将测试夹具注入临时页面，在隔离档案中用种子 479 建图，核对地形、坐标和镜头。默认照亮地图以检查拼接，`--natural` 保留正常视野，`--half` 检查缩小显示，`--touch` 使用触屏布局。结果位于 `build/web/tests/amber/`。

```fish
node web/tests/amber-scenes.cjs firefox ./old-site ./new-site --natural --zones=trollmire,scintillating-caves,portrait
node web/tests/amber-scenes.cjs chromium ./old-site ./new-site --touch
```
