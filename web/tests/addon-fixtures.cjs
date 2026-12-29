'use strict';

// Generate every test package in memory. Never package a user's extensions.
const {execFileSync} = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

function zip(files, {stored = false, descriptor = false} = {}) {
  return execFileSync('python3', ['-B', '-c', [
    'import io,json,struct,sys,zipfile,zlib',
    'def chunk(name, data):',
    '    return struct.pack(">I",len(data))+name+data+struct.pack(">I",zlib.crc32(name+data))',
    'pixel=b"\\x89PNG\\r\\n\\x1a\\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",1,1,8,6,0,0,0))',
    'pixel+=chunk(b"IDAT",zlib.compress(bytes([0,31,122,143,255])))+chunk(b"IEND",b"")',
    'class Pipe(io.BytesIO):',
    '    def seek(self,*args): raise OSError()',
    'files,stored,descriptor=json.load(sys.stdin)',
    'out=Pipe() if descriptor else io.BytesIO()',
    'with zipfile.ZipFile(out,"w",zipfile.ZIP_STORED if stored else zipfile.ZIP_DEFLATED) as z:',
    '    for name,content in files.items():',
    '        if isinstance(content,dict) and content.get("type")=="Buffer": content=bytes(content["data"])',
    '        z.writestr(name,pixel if content is None else bytes(content) if isinstance(content,int) else content)',
    '    z.comment=b"extension fixture"',
    'sys.stdout.buffer.write(out.getvalue())'
  ].join('\n')], {input:JSON.stringify([files, stored, descriptor]), maxBuffer:24*1024*1024});
}

function manifest(id, module = 'tome') {
  return 'long_name = "Test ' + id + '"\nshort_name = "' + id + '"\nfor_module = "' + module +
    '"\nversion = ' + (module === 'boot' ? '{1,0,0}' : '{1,7,6}') +
    '\naddon_version = {1,0,0}\nweight = 20\nhooks = true\n';
}

function addon(id, extra = '') {
  return {'init.lua': manifest(id) + extra, 'hooks/load.lua':'print("QA hook tome ' + id + '")'};
}

function collection(id) {
  const files = {};
  for (const module of ['boot', 'tome']) {
    const folder = module + '-' + id + '/';
    files[folder + 'init.lua'] = manifest(id, module);
    files[folder + 'hooks/load.lua'] = 'print("QA hook ' + module + ' ' + id + '")';
  }
  return files;
}

// Independently generated one-pixel PNGs, never game artwork.
function graphics() {
  return {
    'data/':'', 'data/gfx/':'', 'data/gfx/shockbolt/':'',
    'data/gfx/shockbolt/terrain/qa.png':null,
    'data/gfx/shockbolt/npc/qa.png':null,
    'data/gfx/shockbolt/object/qa.png':null,
    'data/gfx/qa.lua':'return "synthetic"'
  };
}

// Optional local stress test. Add one large stored entry in small blocks so
// no test process needs a multi-gigabyte buffer, including the test runner.
function sizedArchive(dir, name, files, bytes, padding) {
  const file = path.join(dir, name);
  fs.writeFileSync(file, zip(files, {stored:true}));
  const offset = execFileSync('python3', ['-B', '-c', [
    'import os,sys,zipfile',
    'file,total,pad=sys.argv[1:]',
    'n=int(total)-os.stat(file).st_size-76-2*len(pad)',
    'block=bytes(range(256))*4096',
    'with zipfile.ZipFile(file,"a",allowZip64=False) as z:',
    '    with z.open(pad,"w") as out:',
    '        while n>0:',
    '            out.write(block[:n])',
    '            n-=len(block)',
    '    print(z.getinfo(pad).header_offset+30+len(pad))'
  ].join('\n'), file, String(bytes), padding], {encoding:'utf8'});
  if (fs.statSync(file).size !== bytes) throw new Error('Wrong fixture size');
  return {file, start:Number(offset), bytes};
}

module.exports = {zip, manifest, addon, collection, graphics, sizedArchive};
