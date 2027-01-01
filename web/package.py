#!/usr/bin/env python3
"""Create a portable local HTML game and a zip of the static site from a web build."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import re
import zipfile

WEB = Path(__file__).resolve().parent
OUT = WEB.parent / 'build/web'
TITLE = 'ToME4-1.7.6-OpenArt'
ICONS = ('crest.png', 'wyrm.png')
APP_ICONS = ('icon-192.png', 'icon-512.png', 'maskable-512.png', 'apple-touch-icon.png')
SCRIPTS = ('install.js', 'storage.js', 'characters.js', 'recovery.js', 'addons.js', 'addon-manager.js',
           'effects.js', 'music-stream.js', 'music.js', 'asset-cache.js', 'offline.js', 'display.js', 'app.js', 'tome.js')
NOTICES = ('COPYING.txt', 'COPYING-MEDIA.txt', 'OPEN-ART-LICENSE.txt', 'OPEN-ART-CREDITS.txt', 'XIPH-LICENSE.txt')
CACHE_FILES = ('index.html', 'style.css', 'assets.json', 'assets.bin', 'tome.wasm',
               'music-worker.js', 'music-worklet.js',
               *SCRIPTS, *ICONS, *NOTICES, 'manifest.webmanifest', *APP_ICONS)
FILES = (*CACHE_FILES, 'offline-worker.js')
QUICK_START = """ToME4 1.7.6 · Open Art

将压缩包解压到单独目录，在解压目录下运行
python3 -B serve.py

用支持 WebGL 2 和 WebAssembly 的现代浏览器打开 http://127.0.0.1:8765/
保持相同的浏览器配置和端口。静态网站的根目录为 site/，请勿直接双击 site/index.html。
若要双击启动，可使用另行构建的 ToME4-1.7.6-OpenArt.html。

种族、职业、战役、难度和探索模式默认解锁。原有进度与成就保留，DLC 需要另行导入。
主菜单中选“设置与管理 → 网页设置”。进入地图后，在游戏菜单直接选“网页设置”，也可进入“游戏选项”切换标签页。
手机横屏并点右上角的“菜单”。建角或对话时，点上沿的小箭头可使用“输入”和“返回”。桌面按 Ctrl + 逗号可打开快捷工具。
桌面按 F11 切换浏览器全屏，Esc 打开游戏菜单或返回。若 Esc 会退出全屏，可用 F9。
浏览器可能优先处理 Ctrl+W 等组合键。绑定或使用游戏快捷键时，可用数字 1 左侧的反引号键（`）代替 Ctrl。例如，按住反引号键再按 W，游戏收到的就是 Ctrl+W。
桌面在“网页设置”中调整渲染分辨率和界面大小。全屏时把鼠标移到画面上沿中央也能找到“画面”。
更改着色器、雾效或亮度后，先保存角色并返回主菜单，在“网页设置”中点“重启并应用”。
在地图内双指张开放大，捏合缩小。手机点“菜单 → 保存游戏”，桌面按 Ctrl+S。等出现“已保存”和时间再退出。
存档保存在当前浏览器的站点数据里。清理数据或切换浏览器前请在“存档管理”中下载角色备份。
可在“存档管理”中申请持久存储，降低浏览器自动清理的风险。清除站点数据会同时删除最近两份自动备份。
只能从游戏主菜单恢复自己导出的 .te4web 文件。同名角色不会被覆盖。
主菜单打开“设置与管理 → 离线与更新”并下载离线包，显示就绪后可断开站点并从同一网址重新打开。
联网启动、回到前台或恢复连接时会检查离线包更新。回到主菜单后自动切换，也可在“离线与更新”中点“检查更新”。
在“设置与管理”中点“安装游戏”可查看添加到主屏幕的步骤。请在新窗口内确认离线包和角色，安装图标不会自动下载离线包。

新角色默认启用汉化补充 chn-mod 0.3.24。进入游戏后在“游戏选项 → 汉化”中调整随机名称。
已有角色沿用原插件清单。导入的同名插件优先，移除本地版本后可恢复内置版。
从主菜单打开“设置与管理 → 扩展管理”，可导入自己的 .teaa 插件、.teaac DLC、原版 GFX、音效和音乐。
原版图形包在 ToME 1.7.6 安装目录的 game/modules 下，文件名为 tome-gfx.team 或 tome-1.7.6-gfx.team。
导入后重启，默认使用原版贴图。停用或移除后重启恢复 Open Art。
原版音乐包在同一目录，文件名为 tome-music.team 或 tome-1.7.6-music.team。导入并启用后重启，在“网页设置”中开启“背景音乐”。
游戏音效请从同一目录选择 tome.team 或 tome-1.7.6.team。网页不播放通用按钮音。
浏览器只提取已识别的音效，不保存或运行本体和引擎包。重启后点“音效”开启，缺失的音效由程序合成。
启用的文件合计上限 2 GiB。图形包、音效与音乐包可随时停用，角色无需这些包也能读档。
只选可信的原文件，无需解压。角色备份不含扩展，换设备请另存这些文件。
若扩展导致启动失败，可在游戏网址后加 ?safe=1 进入安全模式，停用有问题的扩展。
网页不含原版图片、音效、音乐或字体。音效与音乐默认静音，在“网页设置”中可以分别开启。仅支持本地单机游玩。
引擎、通用媒体与 Open Art 图块的许可不同。
请保留 site/ 下的 COPYING.txt、COPYING-MEDIA.txt、OPEN-ART-LICENSE.txt、OPEN-ART-CREDITS.txt 和 XIPH-LICENSE.txt。
"""


def check_site(site):
    for name in CACHE_FILES:
        path = site / name
        if path.is_symlink() or not path.is_file() or path.stat().st_size == 0:
            raise ValueError(f'Missing local game file {name}. Run ./web/build.sh first.')
    manifest = json.loads((site / 'assets.json').read_text(encoding='utf-8'))
    if (site / 'assets.bin').stat().st_size != manifest['bytes']:
        raise ValueError('The game data size does not match the manifest. Rebuild the site.')
    with (site / 'tome.wasm').open('rb') as wasm:
        if wasm.read(8) != b'\0asm\x01\0\0\0':
            raise ValueError('Invalid WebAssembly engine.')


def versioned_page(site, page):
    # A label for the running page, even without an installed worker. Hash
    # the unstamped HTML so repeat packaging produces identical bytes.
    page, count = re.subn(r'data-revision="(?:[0-9a-f]{10})?"', 'data-revision=""', page)
    if count != 1:
        raise ValueError('Missing or duplicate page revision')
    digest = hashlib.sha256(page.encode())
    for name in CACHE_FILES:
        # assets.json includes the SHA-256 of the whole compressed pack.
        if name not in ('index.html', 'assets.bin'):
            digest.update(name.encode() + b'\0' + hashlib.sha256((site / name).read_bytes()).digest())
    digest.update((WEB / 'offline-worker.js').read_bytes())
    return page.replace('data-revision=""', f'data-revision="{digest.hexdigest()[:10]}"')


def offline_worker(site):
    # Keep the cache tied to a complete build, including the shell and Wasm.
    # A partial upload must not evict the last installed, playable version.
    hashes = {}
    for name in CACHE_FILES:
        digest = hashlib.sha256((site / name).read_bytes()).digest()
        hashes[name] = 'sha256-' + base64.b64encode(digest).decode('ascii')
    index = json.loads((site / 'assets.json').read_text(encoding='utf-8'))
    if index.get('integrity') != hashes['assets.bin']:
        raise ValueError('The compressed pack does not match assets.json. Rebuild the site.')
    body = (f"const packVersion = {json.dumps(index['version'])};\n"
            f"const integrity = {json.dumps(hashes, sort_keys=True)};\n" +
            (site / 'asset-cache.js').read_text(encoding='utf-8') + '\n' +
            (WEB / 'offline-worker.js').read_text(encoding='utf-8'))
    version = hashlib.sha256(body.encode()).hexdigest()
    return f"'use strict';\nconst release = '{version}';\n" + body


def inline_script(source):
    if '</script' in source.lower():
        raise ValueError('Embedded script contains a closing tag')
    return '<script>\n' + source + '\n</script>'


def html(site, output):
    page = (site / 'index.html').read_text(encoding='utf-8')

    def replace(needle, value):
        nonlocal page
        if page.count(needle) != 1:
            raise ValueError(f'Unexpected page template for {needle}')
        page = page.replace(needle, value)

    def encoded(name):
        return base64.b64encode((site / name).read_bytes()).decode('ascii')

    replace('data-build="site"', 'data-build="portable"')
    replace('<link rel="manifest" href="manifest.webmanifest">', '')
    replace('<link rel="apple-touch-icon" sizes="180x180" href="apple-touch-icon.png">', '')
    replace('<meta name="apple-mobile-web-app-title" content="ToME4">', '')
    for icon in ICONS:
        data_url = '"data:image/png;base64,' + encoded(icon) + '"'
        replace(f'src="{icon}"', 'src=' + data_url)
        if icon == 'crest.png':
            replace(f'href="{icon}"', 'href=' + data_url)
    for name in NOTICES:
        replace(f'href="{name}" target="_blank" rel="noopener"',
                f'download="{name}" href="data:text/plain;charset=utf-8;base64,{encoded(name)}"')
    css = (site / 'style.css').read_text(encoding='utf-8')
    replace('<link rel="stylesheet" href="style.css">', '<style>\n' + css + '</style>')
    for name in SCRIPTS:
        if name == 'tome.js':
            continue
        if name in ('install.js', 'asset-cache.js', 'offline.js'):
            replace(f'<script src="{name}"></script>', '')
            continue
        script = inline_script((site / name).read_text(encoding='utf-8'))
        replace(f'<script src="{name}"></script>', script)
    manifest = (site / 'assets.json').read_text(encoding='utf-8').replace('<', r'\u003c')
    embedded = inline_script((WEB / 'standalone.js').read_text(encoding='utf-8'))
    anchor = inline_script((site / 'tome.js').read_text(encoding='utf-8'))
    head, tail = page.split('<script src="tome.js"></script>')
    with output.open('w', encoding='utf-8', newline='\n') as stream:
        stream.write(head)
        stream.write(f'<script type="application/json" id="game-manifest">{manifest}</script>\n')
        for key, name in (('wasm', 'tome.wasm'), ('pack', 'assets.bin'),
                          ('music-worker', 'music-worker.js'), ('music-worklet', 'music-worklet.js')):
            stream.write(f'<script type="application/octet-stream" id="game-{key}">')
            with (site / name).open('rb') as source:
                while data := source.read(3 * 1024 * 1024):
                    stream.write(base64.b64encode(data).decode('ascii'))
            stream.write('</script>\n')
        stream.write(embedded + '\n' + anchor + tail)


def add_member(zf, name, data):
    info = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
    info.compress_type = zipfile.ZIP_STORED if name.endswith(('.bin', '.gz')) else zipfile.ZIP_DEFLATED
    info.external_attr = 0o100644 << 16
    zf.writestr(info, data)


def archive(site, output):
    # Never glob build/web or the site: local logs, tests and saves stay local.
    with zipfile.ZipFile(output, 'w') as zf:
        add_member(zf, 'README.txt', QUICK_START.encode('utf-8'))
        add_member(zf, 'serve.py', (WEB / 'serve.py').read_bytes())
        for name in FILES:
            add_member(zf, 'site/' + name, (site / name).read_bytes())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--worker-only', action='store_true')
    args = parser.parse_args()
    site = OUT / 'site'
    check_site(site)
    page = site / 'index.html'
    page.write_text(versioned_page(site, page.read_text(encoding='utf-8')), encoding='utf-8')
    worker = site / 'offline-worker.js'
    tmp = worker.with_suffix('.tmp')
    tmp.write_text(offline_worker(site), encoding='utf-8')
    tmp.replace(worker)
    if args.worker_only:
        return
    checksums = []
    for action, ext in ((html, '.html'), (archive, '-site.zip')):
        output = OUT / (TITLE + ext)
        tmp = output.with_suffix(output.suffix + '.tmp')
        action(site, tmp)
        tmp.replace(output)
        checksums.append(hashlib.sha256(output.read_bytes()).hexdigest() + '  ' + output.name)
        print(f'{output.name}  {output.stat().st_size / 2**20:.1f} MiB')
    (OUT / (TITLE + '.sha256')).write_text('\n'.join(checksums) + '\n', encoding='ascii')


if __name__ == '__main__':
    main()
