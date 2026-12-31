# 琥珀暮野 · 英雄

从仓库根目录运行 `node tools/open-art/amber/heroes/qa.mjs`，需要 Node 与 ImageMagick 7。QA 文件位于 `build/web/art-qa/heroes/`，包括透明 PNG、64 像素与 32 像素预览、现有 Open Art NPC 对照、狂战士放大图和原始 RGBA 的 SHA-256 清单。重复运行刷新本组 QA。npc-pairs.png 由左至右两两配对，左英雄右 NPC。

集成入口为 index.mjs 导出的同步函数 `heroes(put)`。回调的两个参数为 player/ 相对路径和独立的 16384 字节 64×64 RGBA8 Buffer。模块本身不写文件。映射和切分坐标见 sheets，九宫格从左到右逐行读取。依照 dialogs/Birther.lua 选择的路径覆盖 29 个职业或种族专用图和 16 个种族性别图，职业通用图仍由游戏在不同性别间共享。

1.png 至 5.png 是独立原创透明原稿，使用 Codex 内置 imagegen，transparent_background=true，其余自动，无参考图入参。各同号 txt 是传入的完整提示词，文件末尾换行仅用作文本终止符。生成工具未提供固定随机种子。精确复编直接从已保存原稿开始，无需联网或调用模型。sources.sha256 记录原稿和提示词。

编译时为边界留两像素透明采样空间，按实测间隙分格。使用 base_items/pixels.mjs 的中心加权采样和 OKLab 聚类，每张主体最多 19 色，另留深靛、影色、浅金和暗金四种固定颜色。足圈、落地影、描边和狂战士局部强调均离线栅格化。编译器检查 TC 禁色，QA 另核对文件集、内容唯一性、二值透明、色数与四边最小三像素留白。
