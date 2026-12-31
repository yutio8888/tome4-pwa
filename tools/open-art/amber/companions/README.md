# 琥珀暮野 · 27 个互补职业外观

从 index.mjs 导入同步函数 `companions(put)`。每张只调用一次，例如 `put('player/amber/class_berserker_female.png', rgba)`。rgba 是 64×64、逐行 RGBA8 的 16384 字节 Buffer。模块只生成新增资源，不写文件，不决定游戏内显示逻辑。

## 对接

表中按同号原稿逐行排列，后缀表示新增外观。接入时按原职业键与所选性别查找新增路径，有对应图就使用它，另一外观仍使用无后缀的原键。例如女狂战士使用 player/amber/class_berserker_female.png，男狂战士保留 player/class_berserker.png。原弓手保留为女性外观，男弓手使用 player/amber/class_archer_male.png。职业与性别的对应基于本项目原画的外观分配，全盔、兜帽等模糊造型是本次美术选择。未覆盖其他职业或种族键。

| 图集 | 左 | 中 | 右 |
|---|---|---|---|
| 1 | berserker_female | bulwark_female | archer_male |
| 1 | arcane_blade_male | brawler_female | rogue_male |
| 1 | shadowblade_female | marauder_male | skirmisher_female |
| 2 | archmage_female | alchemist_male | necromancer_female |
| 2 | paladin_female | anorithil_male | wilder_male |
| 2 | wyrmic_female | oozemancer_female | stone_warden_female |
| 3 | reaver_female | cursed_female | chrono_male |
| 3 | psionic_female | adventurer_female | dwarf_warrior_female |
| 3 | dwarf_caster_female | elf_archer_male | elf_caster_female |

## 来源与复编

三张 1254×1254 透明 PNG 各自使用 Codex 内置 imagegen 从文字独立生成，仅传入 transparent_background=true 和 prompt。提示词为同号 txt 去掉文件末尾的换行，其他参数自动，无参考图入参。人物衣冠、装备与互补方向按自有 heroes/1.png 至 3.png 核对。生成工具没有提供随机种子。离线确定性编译从已保存的原稿开始。sources.sha256 记录三个原稿和三个提示词的摘要。

依赖项目的 base_items/pixels.mjs、amber/heroes/index.mjs、Node 和 ImageMagick 7。index.mjs 的 sheets 记录分格坐标。sample 在每个独立格内以 0.42 阈值、中心加权核采样，默认跨度 52，矮人战士 50，矮人施法者 48。女石卫用 52 保证上缘留白。复用 heroes 的 render 以保留相同的 OKLab 限色、TC 检查、深靛轮廓、落地影和浅金足圈。传入新后缀键，避免应用原狂战士专属面部补笔。

## 验证

在仓库根目录独立执行

```fish
node tools/open-art/amber/companions/verify.mjs
```

验证脚本读取原英雄生成器输出，对照前 27 个键和所选后缀，校验来源摘要、内容唯一性、透明像素与二值 alpha、至少 3 像素留白、最多 23 色和足圈底部逐像素一致。第二次调用 companions 逐字节核对复编结果。输出在 build/web/art-qa/companions/。pairs-64.png 和 pairs-32.png 各含 27 对，每对左原右新，按上表排列。manifest.json 包含新旧路径、原稿格号与新图 RGBA 校验值。QA 根目录的独立 PNG 供检查，正式键以回调路径为准。
