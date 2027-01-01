'use strict';

// Original one-shot Web Audio effects. Names are the existing Lua cue API.
// Each preset shapes a burst of filtered noise plus a damped resonator.
// Optional local audio overrides individual cues. Neither playback mode
// needs a URL or shares the game's random state.
const effectGroups = {
  'actions':'achievement arrow coins coins_less death drop eagle_scream gem knife_throw levelup melee melee_hit_squish melee_miss melee_thud punch1 punch2 punch3 punch4 quaff read sling takeoff wear whip_hit whip_miss',
  'talents':'arcane breath brokenglass chant_one chant_three chant_two chop cloud devouringflame dispel distortion earth echo fire fireflash ghoul heal ice icestorm lightning lightning_loud reality_breach scream skeleton slime spell_generic spell_generic2 stardust sun_move sun_whoosh tearing teleport thunderstorm tidalwave warp water',
  'ambient/desert':'desert1 desert2 desert3',
  'ambient/door_creaks':'creak_1 creak_2 creak_3 creak_4 icedoor-break scifi_door',
  'ambient/dungeon':'dungeon1 dungeon2 dungeon3 dungeon4 dungeon5',
  'ambient/forest':'bird1 bird2 bird3 bird4 bird5 bird6 bird7 cricket1 cricket2 wind1 wind2 wind3 wind4',
  'ambient/horror':'ambient_horror_sound_01 ambient_horror_sound_02 ambient_horror_sound_03 ambient_horror_sound_04 ambient_horror_sound_05 ambient_horror_sound_06',
  'ambient/jungle':'jungle1 jungle2 jungle3',
  'ambient/town':'town_large1 town_large2 town_large3 town_large4 town_medium1 town_medium2 town_medium3 town_medium4 town_small1 town_small2',
  'creatures/ants':'ant_1 ant_2 ant_die_1 ant_die_2 ant_die_3 ant_die_4 ant_hit',
  'creatures/bears':'bear_growl_1 bear_growl_2 bear_growl_3 bear_moan_1 bear_moan_2 bear_moan_3 bear_moan_4',
  'creatures/bee':'bee_1 bee_2 bee_3 bee_4 bee_die',
  'creatures/cold_drake':'attack1 attack2 death1 on_hit1 on_hit2',
  'creatures/foxes':'attack_1 bark_1 bark_2 bark_hurt_1 death_1',
  'creatures/ghost':'attack1 attack2 death1 on_hit1 on_hit2 random1',
  'creatures/jelly':'jelly_1 jelly_2 jelly_3 jelly_die_1 jelly_die_2 jelly_hit',
  'creatures/rats':'rat_1 rat_2 rat_3 rat_attack rat_die_1 rat_die_2 rat_hurt_1 rat_hurt_2',
  'creatures/skeletons':'skell_1 skell_2 skell_3 skell_4 skell_die',
  'creatures/snakes':'snake_1 snake_2 snake_3 snake_4 snake_attack snake_die_1 snake_die_2',
  'creatures/swarm':'mswarm_1 mswarm_2 mswarm_3 mswarm_4 mswarm_die',
  'creatures/treants':'treeant_1 treeant_2 treeant_3 treeant_death_1 treeant_death_2',
  'creatures/trolls':'stomp stomp_2 troll_die_1 troll_die_2 troll_growl_1 troll_growl_2 troll_growl_3 troll_growl_4 troll_moan_1 troll_moan_2',
  'creatures/wolves':'wolf_attack_1 wolf_growl_1 wolf_howl_1 wolf_howl_2 wolf_howl_3 wolf_hurt_1 wolf_hurt_2',
  'creatures/worms':'worm_1 worm_2 worm_3 worm_4 worm_die_1 worm_die_2',
  'ui':'subtle_button_sound'
};

class GameEffects {
  static clips = new Set(Object.entries(effectGroups).flatMap(([group, names]) =>
    names.split(' ').map(name => group + '/' + name)));

  constructor(debug) {
    this.debug = debug;
    this.clips = GameEffects.clips;
    this.local = new Map();
    this.failed = new Set();
    this.cache = new Map();
    this.cacheBytes = 0;
    this.ambient = new Set();
    this.last = new Map();
    this.active = new Set();
    this.pending = 0;
    this.generation = 0;
    this.enabled = false;
    this.context = null;
  }

  async enable() {
    if (!this.context) {
      this.context = new AudioContext({latencyHint:'interactive'});
      this.output = this.context.createGain();
      this.output.gain.value = 0.36;
      this.output.connect(this.context.destination);
    }
    this.enabled = true;
    this.generation++;
    await this.context.resume();
  }

  silence() {
    this.generation++;
    this.last.clear();
    this.ambient.clear();
    for (const sound of this.active) sound.stop();
    this.active.clear();
    if (this.context) this.context.suspend().catch(() => {});
  }

  disable() {
    this.enabled = false;
    this.silence();
  }

  resume(restoring = false) {
    // A rapid tab switch can race the pending suspend() while the
    // observable state is still "running". Queue the resume in order.
    if (this.enabled && !document.hidden && (restoring || this.context.state !== 'running'))
      this.context.resume().catch(() => {});
  }

  close() {
    this.disable();
    if (this.context) this.context.close().catch(() => {});
    this.context = null;
    this.local.clear();
    this.failed.clear();
    this.cache.clear();
    this.cacheBytes = 0;
  }

  async decode(bytes, ctx) {
    // Web Audio consumes its input. Keep the small original buffer intact
    // for browsers without native Vorbis decoding.
    if (!this.useVorbisFallback) {
      try {
        const audio = await ctx.decodeAudioData(bytes.slice().buffer);
        if (audio.duration > 0 && audio.duration <= 20.1 && audio.numberOfChannels <= 2) return audio;
      } catch { /* Try the bundled decoder below. */ }
    }
    if (ctx !== this.context || ctx.state === 'closed') throw new Error('Audio context closed');
    if (!bytes.length || bytes.length > 256 * 1024) throw new Error('Invalid effect size');
    const ptr = Module.ccall('te4_decode_effect', 'number', ['array','number'], [bytes, bytes.length]);
    if (!ptr) throw new Error('Invalid Vorbis effect');
    try {
      const memory = Module.HEAPU8.buffer;
      const [rate, channels, frames] = new Uint32Array(memory, ptr, 3);
      const audio = ctx.createBuffer(channels, frames, rate);
      for (let c = 0; c < channels; ++c)
        audio.getChannelData(c).set(new Float32Array(memory, ptr + 12 + c * frames * 4, frames));
      this.useVorbisFallback = true;
      return audio;
    } finally {
      Module._free(ptr);
    }
  }

  async load(cue) {
    const read = this.local.get(cue), ctx = this.context;
    if (read && !this.failed.has(cue)) {
      try {
        // Reading the Blob asynchronously also lets any Lua callback unwind
        // before the optional Wasm decoder runs.
        const bytes = await read();
        if (ctx !== this.context) throw new Error('Audio context closed');
        return await this.decode(bytes, ctx);
      } catch (error) {
        if (ctx !== this.context || ctx.state === 'closed') throw error;
        this.failed.add(cue);
        if (this.debug) console.warn('Using synthesized sound for', cue, error);
      }
    }
    return this.synthesize(cue);
  }

  async synthesize(cue) {
    if (!this.clips.has(cue)) throw new Error('Unknown effect');
    let seed = 2731;
    for (const c of cue) seed = (Math.imul(seed, 31) + c.charCodeAt(0)) >>> 0;
    const noise = () => {
      seed = (Math.imul(1664525, seed) + 1013904223) >>> 0;
      return seed / 2147483648 - 1;
    };
    const rate = 24000;
    // duration, pitch (Hz), pitch drift, noise level, low-pass coefficient, amplitude
    let preset;
    if (cue.startsWith('ui/')) preset = [.055, 670, -.25, .32, .48, .31];
    else if (/coins|achievement|levelup|gem/.test(cue)) preset = [.32, 1670, -.007, .04, .8, .43];
    else if (/wind|town|desert|dungeon|horror/.test(cue)) preset = [1.6, 93, -.04, 1, .048, .63];
    else if (/bird|cricket|eagle/.test(cue)) preset = [.37, 2410, .43, .055, .64, .16];
    else if (/door_creaks/.test(cue)) preset = [.44, 205, -.68, .62, .15, .48];
    else if (/creatures/.test(cue)) preset = [.29, 112, -.58, .54, .17, .61];
    else if (/fire|lightning|thunder|explosion|cloud/.test(cue)) preset = [.56, 90, -.66, .81, .26, .77];
    else if (/arrow|miss|whip|throw|sling|breath/.test(cue)) preset = [.17, 550, -.69, .94, .38, .53];
    else if (/read|quaff|water|slime|squish/.test(cue)) preset = [.21, 296, .81, .65, .32, .43];
    else if (/talents/.test(cue)) preset = [.34, 314, .73, .41, .33, .49];
    else preset = [.146, 175, -.81, .53, .45, .74];
    const [time, base, slide, mix, filter, volume] = preset;
    const buffer = this.context.createBuffer(1, Math.floor(rate * time), rate);
    const samples = buffer.getChannelData(0);
    const pitch = base * (1 + .15 * noise());
    const attack = time >= 1 ? .29 : .003;
    const angle = 2 * Math.PI * pitch / rate;
    let smooth = 0, phase = 0;
    for (let i = 0; i < samples.length; i++) {
      const t = i / samples.length;
      smooth += filter * (noise() - smooth);
      phase += angle * (1 + slide * t);
      const env = Math.min(1, i / (attack * rate)) * (1 - t) ** (time >= 1 ? 1.4 : 3);
      const tone = .71 * Math.sin(phase) + .27 * Math.sin(2.43 * phase);
      samples[i] = volume * env * (mix * smooth + (1-mix) * tone);
    }
    return buffer;
  }

  trim() {
    while (this.cache.size > 24 || this.cacheBytes > 16 * 1024 * 1024) {
      const cue = this.cache.keys().next().value;
      this.cacheBytes -= this.cache.get(cue).bytes;
      this.cache.delete(cue);
    }
  }

  sample(cue) {
    let entry = this.cache.get(cue);
    if (entry) this.cache.delete(cue);
    else {
      entry = {bytes:0};
      entry.promise = this.load(cue).then(buffer => {
        if (this.cache.get(cue) === entry) {
          entry.bytes = buffer.numberOfChannels * buffer.length * 4;
          this.cacheBytes += entry.bytes;
          this.trim();
        }
        return buffer;
      }, error => {
        if (this.cache.get(cue) === entry) this.cache.delete(cue);
        throw error;
      });
    }
    this.cache.set(cue, entry);
    this.trim();
    return entry.promise;
  }

  async play(name, pitch = 1, volume = 1, x = 0, y = 0, min = 0, max = 0, channel = '') {
    // Ignore the generic UI click before touching either the local or
    // synthesized sample cache. Inventory and world actions still play.
    if (name === 'ui/subtle_button_sound') return false;
    const ctx = this.context;
    if (!this.enabled || document.hidden || ctx.state !== 'running' || this.pending + this.active.size >= 12)
      return false;
    const cue = name.includes('%d') ? name.replace('%d', min + Math.floor(Math.random() * (max - min + 1))) : name;
    if (!this.clips.has(cue) || ![pitch, volume, x, y].every(Number.isFinite)) return false;
    const now = ctx.currentTime;
    if (now - this.last.get(cue) < 0.045 || (channel && this.ambient.has(channel))) return false;
    this.last.set(cue, now);
    const id = this.generation;
    if (channel) this.ambient.add(channel);
    let playing = false;
    this.pending++;
    try {
      const sample = await this.sample(cue);
      if (id !== this.generation || document.hidden || ctx.state !== 'running') return false;
      const source = ctx.createBufferSource();
      source.buffer = sample;
      source.playbackRate.value = Math.max(0.25, Math.min(4, pitch));
      const gain = ctx.createGain();
      // Keep action cues audible without boosting the wind.
      const level = GameEffects.levels[cue] ?? 1;
      gain.gain.value = level * Math.max(0, Math.min(2, volume)) / (1 + Math.hypot(x, y) / 9);
      source.connect(gain);
      if (x && ctx.createStereoPanner) {
        const pan = ctx.createStereoPanner();
        pan.pan.value = Math.max(-0.8, Math.min(0.8, x / 12));
        gain.connect(pan).connect(this.output);
      } else {
        gain.connect(this.output);
      }
      source.onended = () => {
        this.active.delete(source);
        if (channel && id === this.generation) this.ambient.delete(channel);
      };
      source.start();
      playing = true;
      this.active.add(source);
      if (this.debug) console.log('[SFX]', cue, pitch, volume, x, y);
      return true;
    } catch (error) {
      if (this.debug) console.warn('Sound unavailable', cue, error);
      return false;
    } finally {
      if (channel && !playing && id === this.generation) this.ambient.delete(channel);
      this.pending--;
    }
  }
}

GameEffects.levels = {
  'actions/coins':0.5, 'actions/eagle_scream':0.32, 'actions/melee':0.3,
  'actions/melee_hit_squish':0.3, 'actions/melee_miss':0.3,
  'talents/breath':0.5, 'talents/fireflash':0.5,
  'ambient/town/town_small1':0.28, 'ambient/town/town_small2':0.28,
  'ambient/door_creaks/creak_1':0.35, 'ambient/door_creaks/creak_2':0.35,
  'ambient/door_creaks/creak_3':0.35, 'ambient/door_creaks/creak_4':0.35,
  'ambient/door_creaks/icedoor-break':0.35
};

if (typeof module !== 'undefined') module.exports = GameEffects;
