# 琥珀暮野 · 对话肖像

仓库根目录离线验证命令

```fish
node tools/open-art/amber/portraits/verify.mjs
```

验证环境使用 Node v26.15.1 和 ImageMagick 7.1.2-38 Q16-HDRI。输出限于 build/web/art-qa/portraits/，包括 39 张 PNG32、grid-128.png、grid-64.png 和 manifest.json。清单记录每张原始 RGBA 的 SHA-256。集成端从 index.mjs 导入同步函数 portraits(put)，每次回调收到 portrait/ 相对路径与独立的 65536 字节 128×128 RGBA8 Buffer，按行从左上开始。模块不写磁盘。

## 原稿与映射

使用 Codex 内置 imagegen 分四次独立生成，每次只传入 prompt 与 transparent_background=false。prompt 为同号 txt 去掉文件末尾一个换行符，无参考图片，其余均为工具默认设置。生成工具没有提供种子。原稿带青黛底色，透明外缘由编译器生成。sources.sha256 保存源图和提示词的校验值。请用已保存的 PNG 确定性复编，重新生成图像会得到不同设计。

index.mjs 的 layouts 按行记录原图尺寸、列行数和全部输出文件名。第 1 张 4×4 为 8 族各两张，与英雄的衣冠和主色对应。第 2、3 张各 3×3 为对话人物，第 4 张 3×2 仅用前五格，右下日出备选未使用。没有新增游戏键。

## Lua 语义

- dialogs/Chat.lua 的映射按已有资源选择 player、npc、terrain 等同名肖像，unknown 是后备图。名字仅用于离线映射，生成只描述通用身份、种族和装备。
- data/quests/antimagic.lua 与 data/chats/antimagic-end.lua 指向递药剂的严肃男战士。data/quests/lightning-overload.lua 与 data/chats/derth-attack-over.lua 指向受惊的半身人农夫。data/chats/lumberjack-quest.lua 对应受伤求救的男性伐木工。
- data/zones/temple-of-creation/npcs.lua 分别描述佩明珠的男性娜迦与兼具鲨鱼和龙特征的水龙。白毛耶克、深钢甲半身人女领袖、金甲女性骑士、丝袍女性法师、精灵珠宝匠与时间法师等使用各自的 NPC 身份区分。
- data/chats/last-hope-lost-merchant.lua 将商店作为对话显示实体，使用棚顶与宝箱，和行商本人的肖像分开。data/quests/high-peak.lua 的 win 使用星光、月桂与胜利杯。未知说话者使用无面兜帽。

## 像素与检查

各格边界向内取整后再退 3 个原稿像素。以 5×5 中心加权核采样到 116×116，暗部向青黛偏移，复用 base_items/pixels.mjs 的 OKLab 限色和 TC 检查。42 色画面加 5 色切角细金框，外圈 2 像素全透明。验证使用边线带测试色的合成格子逐点检查取样，另检查原稿尺寸、文件集、RGBA8、透明模板、可见色数与内容唯一性。两种尺寸的预览用于检查实际构图和清晰度。
