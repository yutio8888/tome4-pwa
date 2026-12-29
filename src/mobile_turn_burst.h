/* Private main-loop helpers. Pin keys once per main VM so even a missing
 * field never requires interning a string in the tick path. */
enum te4_turn_key {
	TK_CONFIG, TK_SETTINGS, TK_MOBILE, TK_PAUSED, TK_SLICED, TK_DIALOGS,
	TK_LEVEL, TK_PLAYER, TK_DEAD, TK_RUNNING, TK_RESTING, TK_ENERGY,
	TK_VALUE, TK_THRESHOLD, TK_CURSOR, TK_PROCS, TK_GAIN, TK_MOD, TK_SPEED, TK_DEPTH,
	TK_CREATING, TK_TARGET, TK_MODE, TK_COROUTINES, TK_SAVING, TK_USED, TK_X, TK_Y, TK_COUNT
};
static int turn_keys[TK_COUNT];
static bool turn_mobile_default, turn_keys_ready;
#ifdef __EMSCRIPTEN__
static bool turn_browser = true;
#else
static bool turn_browser;
#endif

/* Stack-owned by one ordinary main-loop iteration. Old Lua never claims
 * the clock, leaving the original 12 ms admission policy intact. */
struct te4_turn_batch {
	lua_State *vm;
	const void *game;
	Uint64 start, last, budget;
	bool negotiated, extra;
	const void *writer;
};
static struct te4_turn_batch *active_turn_batch;
/* The energy loop consumes active_turn_batch before Game:tick runs its
 * coroutines. Keep the writer slot until the protected tick returns. */
static struct te4_turn_batch *save_turn_batch;
static int te4_turn_remaining_ms(lua_State *vm);
static int te4_browser_save_slice(lua_State *vm);

static void te4_init_mobile_turn_keys(lua_State *vm)
{
	static const char *const names[] = {
		"config", "settings", "mobile_ui", "paused", "_tick_time_sliced", "dialogs",
		"level", "player", "dead", "running", "resting", "energy",
		"value", "energy_to_act", "last_iteration", "turn_procs", "energy_per_tick", "mod", "global_speed", "_tick_in_progress",
		"creating_player", "target_co", "target_mode", "__coroutines", "savefilepipe", "used", "x", "y"
	};
	/* Leave room for the caller's stack and the raw lookup scratch slots. */
	active_turn_batch = NULL;
	save_turn_batch = NULL;
	turn_keys_ready = lua_checkstack(vm, 64);
	if (!turn_keys_ready) return;
	for (int i = 0; i < TK_COUNT; ++i) {
		lua_pushstring(vm, names[i]);
		turn_keys[i] = luaL_ref(vm, LUA_REGISTRYINDEX);
	}
	/* Only the main VM calls this initializer, after luaopen_core. */
	lua_getglobal(vm, "core");
	lua_getfield(vm, -1, "game");
	lua_pushcfunction(vm, te4_turn_remaining_ms);
	lua_setfield(vm, -2, "_mobileTurnRemainingMs");
	if (turn_browser) {
		lua_pushcfunction(vm, te4_browser_save_slice);
		lua_setfield(vm, -2, "_browserSaveSlice");
	}
	lua_pop(vm, 2);
#ifdef __ANDROID__
	turn_mobile_default = true;
#else
	const char *mode = getenv("TE4_MOBILE_UI");
	turn_mobile_default = mode && !strcmp(mode, "1");
#endif
}

/* table is an absolute index, already type checked by the caller. */
static void te4_turn_get(lua_State *vm, int table, enum te4_turn_key key)
{
	lua_rawgeti(vm, LUA_REGISTRYINDEX, turn_keys[key]);
	lua_rawget(vm, table);
}

static bool te4_turn_flag(lua_State *vm, int table, enum te4_turn_key key)
{
	te4_turn_get(vm, table, key);
	bool set = lua_toboolean(vm, -1);
	lua_pop(vm, 1);
	return set;
}

/* Match the defaults used by GameEnergyBased:tickLevel(). */
static bool te4_turn_factor(lua_State *vm, int table, enum te4_turn_key key, lua_Number *factor)
{
	te4_turn_get(vm, table, key);
	bool valid = lua_isnil(vm, -1) || lua_type(vm, -1) == LUA_TNUMBER;
	*factor = lua_type(vm, -1) == LUA_TNUMBER ? lua_tonumber(vm, -1) : 1;
	lua_pop(vm, 1);
	return valid;
}

struct te4_turn_state {
	const void *game, *level, *player, *turn_procs, *writer;
	lua_Number energy, x, y;
	bool has_last_iteration, sliced, can_act;
};

/* A new writer must run its first tick without batching. A suspended
 * writer gets a chance to opt in from Game:tick. A different writer,
 * completion or lack of opt-in then ends the batch. */
static bool te4_turn_writer(lua_State *vm, int game, const void **writer)
{
	te4_turn_get(vm, game, TK_COROUTINES);
	if (!lua_istable(vm, -1)) {
		lua_pop(vm, 1);
		return false;
	}
	te4_turn_get(vm, lua_gettop(vm), TK_SAVING);
	lua_State *thread = lua_tothread(vm, -1);
	bool ok = lua_isnil(vm, -1) || (thread && lua_status(thread) == LUA_YIELD);
	*writer = thread;
	lua_pop(vm, 2);
	return ok;
}

/* Only the background pipe calls this, immediately before resume. Do not
 * throttle forceWait, non-batched ticks or a different game/coroutine. */
static int te4_browser_save_slice(lua_State *vm)
{
	struct te4_turn_batch *batch = save_turn_batch;
	bool resume = true;
	if (batch && batch->vm == vm && lua_istable(vm, 1) &&
		lua_topointer(vm, 1) == batch->game && lua_isthread(vm, 2)) {
		const void *writer;
		if (te4_turn_writer(vm, 1, &writer) && writer == lua_tothread(vm, 2)) {
			resume = batch->writer != writer;
			if (!batch->writer) batch->writer = writer;
		}
	}
	lua_pushboolean(vm, resume);
	return 1;
}

static bool te4_query_mobile_turn_burst(lua_State *vm, struct te4_turn_state *state)
{
	if (!vm || !turn_keys_ready || current_game < 0 || !lua_checkstack(vm, 8)) return false;
	int top = lua_gettop(vm);
	int game = top + 1, player = top + 2;
	bool eligible = false;

	/* Match util.isMobileUI, including explicit opt-out on Android. */
	te4_turn_get(vm, LUA_GLOBALSINDEX, TK_CONFIG);
	if (!lua_istable(vm, -1)) goto done;
	te4_turn_get(vm, top + 1, TK_SETTINGS);
	if (!lua_istable(vm, -1)) goto done;
	te4_turn_get(vm, top + 2, TK_MOBILE);
	/* Both desktop and touch browsers advance only once per animation frame. */
	if (!turn_browser && (lua_isnil(vm, -1) ? !turn_mobile_default :
		(!lua_isboolean(vm, -1) || !lua_toboolean(vm, -1)))) goto done;
	lua_settop(vm, top);

	lua_rawgeti(vm, LUA_REGISTRYINDEX, current_game);
	if (!lua_istable(vm, game)) goto done;
	state->game = lua_topointer(vm, game);
	state->writer = NULL;
	te4_turn_get(vm, game, TK_PAUSED);
	if (!lua_isboolean(vm, -1) || lua_toboolean(vm, -1)) goto done;
	lua_pop(vm, 1);
	if (turn_browser) {
		/* A dialog or pending target must get control before another tick. */
		if (te4_turn_flag(vm, game, TK_CREATING) || te4_turn_flag(vm, game, TK_TARGET)) goto done;
		te4_turn_get(vm, game, TK_MODE);
		if (lua_type(vm, -1) == LUA_TSTRING && !strcmp(lua_tostring(vm, -1), "exclusive")) goto done;
		lua_pop(vm, 1);
		if (!te4_turn_writer(vm, game, &state->writer)) goto done;
	}
	state->sliced = te4_turn_flag(vm, game, TK_SLICED);
	te4_turn_get(vm, game, TK_DIALOGS);
	if (!lua_istable(vm, -1)) goto done;
	lua_rawgeti(vm, -1, 1);
	if (!lua_isnil(vm, -1)) goto done;
	lua_pop(vm, 2);
	te4_turn_get(vm, game, TK_LEVEL);
	if (!lua_istable(vm, -1)) goto done;
	state->level = lua_topointer(vm, -1);
	te4_turn_get(vm, game + 1, TK_CURSOR);
	state->has_last_iteration = !lua_isnil(vm, -1);
	lua_pop(vm, 2);
	te4_turn_get(vm, game, TK_PLAYER);
	if (!lua_istable(vm, player) || te4_turn_flag(vm, player, TK_DEAD) ||
		te4_turn_flag(vm, player, TK_RUNNING) || te4_turn_flag(vm, player, TK_RESTING)) goto done;
	state->player = lua_topointer(vm, player);
	te4_turn_get(vm, player, TK_PROCS);
	if (!lua_isnil(vm, -1) && !lua_istable(vm, -1)) goto done;
	state->turn_procs = lua_topointer(vm, -1);
	lua_pop(vm, 1);
	te4_turn_get(vm, player, TK_ENERGY);
	if (!lua_istable(vm, -1)) goto done;
	if (turn_browser) {
		if (!te4_turn_flag(vm, player, TK_PLAYER) || !te4_turn_flag(vm, player + 1, TK_USED)) goto done;
		te4_turn_get(vm, player, TK_X);
		te4_turn_get(vm, player, TK_Y);
		if (lua_type(vm, -2) != LUA_TNUMBER || lua_type(vm, -1) != LUA_TNUMBER) goto done;
		state->x = lua_tonumber(vm, -2);
		state->y = lua_tonumber(vm, -1);
		lua_pop(vm, 2);
	}
	te4_turn_get(vm, player + 1, TK_VALUE);
	if (lua_type(vm, -1) != LUA_TNUMBER) goto done;
	state->energy = lua_tonumber(vm, -1);
	lua_pop(vm, 1);
	lua_Number mod, speed;
	if (!te4_turn_factor(vm, player + 1, TK_MOD, &mod) ||
		!te4_turn_factor(vm, player, TK_SPEED, &speed)) goto done;
	te4_turn_get(vm, game, TK_GAIN);
	if (lua_type(vm, -1) != LUA_TNUMBER) goto done;
	lua_Number gain = lua_tonumber(vm, -1) * mod * speed;
	te4_turn_get(vm, game, TK_THRESHOLD);
	if (lua_type(vm, -1) != LUA_TNUMBER) goto done;
	lua_Number threshold = lua_tonumber(vm, -1);
	state->can_act = state->energy + gain >= threshold;
	eligible = state->energy < threshold;
done:
	lua_settop(vm, top);
	return eligible;
}

static struct te4_turn_batch te4_begin_turn_batch(lua_State *vm, const void *game)
{
	Uint64 start = SDL_GetTicksNS();
#ifdef __EMSCRIPTEN__
	Uint64 budget = requested_fps >= 60 ? 6500000ULL : 10000000ULL;
#else
	Uint64 budget = 12000000ULL;
#endif
	return (struct te4_turn_batch){ vm, game, start, start, budget, false, false, NULL };
}

/* Subtract only after checking ordering. A clock reversal closes this batch. */
static Uint64 te4_turn_remaining_ns(struct te4_turn_batch *batch)
{
	Uint64 current = SDL_GetTicksNS();
	if (current < batch->last || current - batch->start >= batch->budget) {
		batch->budget = 0;
		return 0;
	}
	batch->last = current;
	return batch->budget - (current - batch->start);
}

/* At most one successful claim per protected on_tick. Never expose an
 * absolute timestamp, or let a callback extend an existing deadline. */
static int te4_turn_remaining_ms(lua_State *vm)
{
	struct te4_turn_batch *batch = active_turn_batch;
	if (!batch || vm != batch->vm || lua_topointer(vm, 1) != batch->game ||
		lua_type(vm, 2) != LUA_TNUMBER || current_game < 0 || exit_engine ||
		core_def->corenum || tickPaused || !SDL_GetAtomicInt(&app_is_active) ||
		SDL_GetAtomicInt(&app_lifecycle_dirty) || current_redraw_type != redraw_type_normal ||
		renderer_redraw_is_reentrant()) return 0;
	lua_Number ms = lua_tonumber(vm, 2);
#ifdef __EMSCRIPTEN__
	if (ms < 4 || ms > 10 || ms != (int)ms) return 0;
#else
	if (ms != 8 && ms != 12) return 0;
#endif
	lua_rawgeti(vm, LUA_REGISTRYINDEX, current_game);
	if (!lua_rawequal(vm, -1, 1)) return 0;
	te4_turn_get(vm, 1, TK_DEPTH);
	if (lua_type(vm, -1) != LUA_TNUMBER || lua_tonumber(vm, -1) != 1) return 0;
#ifdef TE4_RENDERER_CAPTURE_RUNNER
	/* Fixed capture supplies a virtual core.game.getTime(), including zero
	 * before the first redraw. Keep its Lua slices independent of wall time. */
	extern int te4_renderer_capture_time_millis(uint64_t *out_millis);
	uint64_t capture_millis;
	if (te4_renderer_capture_time_millis(&capture_millis)) return 0;
#endif

	active_turn_batch = NULL;
	batch->negotiated = true;
#ifdef __EMSCRIPTEN__
	/* Align the browser batch ceiling to the frame's adaptive slice budget
	 * (6..9 ms at 60 FPS, 10 ms at 30 FPS) on the first tick, then strictly
	 * share that remaining budget across any back-to-back burst ticks. */
	Uint64 ms_ns = (Uint64)(int)ms * 1000000ULL;
	if (!batch->extra) batch->budget = ms_ns;
	Uint64 remaining = te4_turn_remaining_ns(batch);
	if (remaining > ms_ns) remaining = ms_ns;
#else
	Uint64 remaining = te4_turn_remaining_ns(batch);
	/* Keep the first high-refresh slice anchored at Lua's slice start.
	 * Extras share the 12 ms batch, capped at one configured slice. */
	if (ms == 8 && remaining && (!batch->extra || remaining > 8000000ULL))
		remaining = 8000000ULL;
#endif
	lua_pushnumber(vm, remaining / 1000000.0);
	return 1;
}

static bool te4_run_turn_tick(struct te4_turn_batch *batch)
{
	active_turn_batch = batch;
	if (turn_browser) save_turn_batch = batch;
	bool ok = on_tick();
	active_turn_batch = NULL;
	save_turn_batch = NULL;
	return ok;
}

/* Both kinds of burst must recheck the deadline after pumping events and
 * after unlocking: either can consume the last fraction of a frame. */
static bool te4_run_extra_tick(struct te4_turn_batch *batch)
{
	if (te4_has_pending_interrupt_event() || SDL_GetAtomicInt(&app_lifecycle_dirty) ||
		SDL_HasEvents(SDL_EVENT_WINDOW_RESIZED, SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED) ||
		SDL_HasEvents(SDL_EVENT_DID_ENTER_BACKGROUND, SDL_EVENT_DID_ENTER_FOREGROUND)) return false;
	SDL_LockMutex(realtimeLock);
	bool run = te4_turn_remaining_ns(batch) && !realtime_timer_id && SDL_GetAtomicInt(&app_is_active) && !tickPaused &&
		!SDL_GetAtomicInt(&app_lifecycle_dirty);
	if (run) realtime_pending = 1;
	SDL_UnlockMutex(realtimeLock);
	if (!run) return false;
	if (batch->negotiated || turn_browser) {
		run = te4_turn_remaining_ns(batch) &&
			SDL_GetAtomicInt(&app_is_active) && !SDL_GetAtomicInt(&app_lifecycle_dirty);
	}
	bool ok = run && te4_run_turn_tick(batch);
	SDL_LockMutex(realtimeLock);
	realtime_pending = 0;
	SDL_UnlockMutex(realtimeLock);
	return ok;
}

/* The first tick and all extras share one deadline, including Lua's
 * checks between actors. Reserve 2 ms for a suspended background writer
 * at the start of the batch. A resume must never renew that budget. */
static bool te4_begin_travel_batch(lua_State *vm, struct te4_turn_batch *batch)
{
	if (!turn_keys_ready || current_game < 0 || SDL_GetAtomicInt(&app_lifecycle_dirty) ||
		!lua_checkstack(vm, 4)) return false;
	lua_rawgeti(vm, LUA_REGISTRYINDEX, current_game);
	const void *game = lua_istable(vm, -1) ? lua_topointer(vm, -1) : NULL;
	const void *writer;
	bool sharing = game && te4_turn_writer(vm, lua_gettop(vm), &writer) && writer;
	lua_pop(vm, 1);
	if (!game) return false;
	*batch = te4_begin_turn_batch(vm, game);
	batch->budget = sharing ? 7000000ULL : 5000000ULL;
	batch->extra = true; /* The first claim must not extend this deadline. */
	return true;
}

static void te4_browser_travel_burst(struct te4_turn_batch *batch, lua_Integer serial, lua_Integer session)
{
	lua_State *vm = batch->vm;
	for (int extra = 0; extra < 23; ++extra) {
		lua_Integer move, id;
		if (!te4_turn_remaining_ns(batch) || exit_engine || core_def->corenum || tickPaused ||
			current_game < 0 || !SDL_GetAtomicInt(&app_is_active) || SDL_GetAtomicInt(&app_lifecycle_dirty) ||
			(renderer_current_context() && te4_renderer_context_is_frame_active(renderer_current_context()))) break;
		lua_rawgeti(vm, LUA_REGISTRYINDEX, current_game);
		const void *writer;
		bool same = lua_topointer(vm, -1) == batch->game &&
			te4_turn_writer(vm, lua_gettop(vm), &writer) && batch->writer == writer;
		lua_pop(vm, 1);
		if (!same || !te4_run_extra_tick(batch) ||
			!te4_query_autoexplore_burst(vm, &move, &id) || move != serial || id != session) break;
	}
}

static void te4_mobile_turn_burst(lua_State *vm, struct te4_turn_state previous, struct te4_turn_batch *batch)
{
	/* The first tick may have skipped slicing and never claimed a budget. */
	batch->extra = true;
	for (int extra = 0; extra < 11; ++extra) {
		struct te4_turn_state next;
		if (!te4_turn_remaining_ns(batch)) break;
		if (exit_engine || core_def->corenum || tickPaused || !SDL_GetAtomicInt(&app_is_active) ||
			SDL_GetAtomicInt(&app_lifecycle_dirty) ||
			(renderer_current_context() && te4_renderer_context_is_frame_active(renderer_current_context()))) break;
		/* Actor:act replaces turn_procs. Also stop at a predicted action
		 * boundary even when a cheap action left a net energy gain. */
		if (!te4_query_mobile_turn_burst(vm, &next) || next.sliced ||
			previous.game != next.game || previous.level != next.level ||
			previous.player != next.player || previous.turn_procs != next.turn_procs ||
			(turn_browser && (previous.x != next.x || previous.y != next.y ||
				previous.writer != next.writer || batch->writer != next.writer)) ||
			previous.can_act || next.energy < previous.energy) break;
		/* Finishing a slice or the entities after a paused player can
		 * complete a sweep without visiting the player again. */
		if (next.energy == previous.energy && !previous.sliced &&
			!(previous.has_last_iteration && !next.has_last_iteration)) break;
		previous = next;
		if (!te4_run_extra_tick(batch)) break;
	}
}
