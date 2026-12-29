'use strict';

// Also evaluated in the WebKitGTK test. Dispatch to the actual SDL canvas
// and check the setting written by the game's map, not a DOM zoom effect.
async function pinch() {
  const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
  const scale = visualViewport.scale;
  const file = '/user/.t-engine/4.0/settings/mobile_map_zoom.cfg';
  const zoom = () => Module.FS.analyzePath(file).exists ?
    Number(Module.FS.readFile(file, {encoding:'utf8'}).split('=')[1]) : 1;
  const results = {};
  async function run(mode, first, last, cancel = false) {
    const before = zoom();
    function fire(phase, count, gap, indices) {
      const point = i => ({
        clientX:420 + (i === 0 ? -gap : gap) / 2, clientY:203, identifier:52+i, target:canvas
      });
      if (mode !== 'touch') {
        const type = {start:'pointerdown', move:'pointermove', end:'pointerup', cancel:'pointercancel'}[phase];
        for (const i of indices) canvas.dispatchEvent(new PointerEvent(type, {
          bubbles:true, cancelable:true, pointerType:'touch', pointerId:48+i, isPrimary:i===0,
          button:phase === 'move' && mode !== 'button0' ? -1 : 0,
          buttons:phase === 'cancel' || phase === 'end' ? 0 : 1, ...point(i)
        }));
      }
      if (mode === 'both' || mode === 'touch') {
        const targets = Array.from({length:count}, (_,i) => point(i));
        const e = new Event('touch' + phase, {bubbles:true, cancelable:true});
        Object.assign(e, {changedTouches:indices.map(point), touches:targets, targetTouches:targets});
        canvas.dispatchEvent(e);
        if (e.defaultPrevented !== (phase !== 'start' || count === 2)) throw Error('Unexpected ' + phase);
      }
    }
    fire('start', 1, first, [0]);
    await wait(45);
    fire('start', 2, first, [1]);
    await wait(45);
    for (let i = 1; i <= 9; i++) {
      fire('move', 2, first + (last - first) * i / 9, [0,1]);
      await wait(35);
    }
    if (cancel) fire('cancel', 0, last, [0,1]);
    else {
      fire('end', 1, last, [1]);
      await wait(45);
      fire('end', 0, last, [0]);
    }
    await wait(320);
    results[mode] = zoom();
    if (scene !== 2 || scale !== visualViewport.scale || (zoom() - before) * (last - first) <= 0)
      throw Error('Pinch failed ' + mode + ' ' + before + ' -> ' + zoom() + ' scale ' + visualViewport.scale);
  }
  await run('touch', 65, 117, true); // No pointer events, short movement, then interruption.
  await run('button0', 170, 55);
  await run('both', 60, 187);
  await run('pointer', 162, 62);
  return results;
}

if (typeof module !== 'undefined') module.exports = pinch;
