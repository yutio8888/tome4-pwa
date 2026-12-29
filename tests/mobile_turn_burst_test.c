/* cc -Isrc tests/mobile_turn_burst_test.c $(pkg-config --libs luajit sdl3) -o burst-test
 * For fixed timing also add -DTE4_RENDERER_CAPTURE_RUNNER -ffunction-sections
 * -Wl,--gc-sections $(pkg-config --cflags luajit sdl3) tests/renderer_capture_runner.c */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <SDL3/SDL.h>
#include <luajit-2.1/lua.h>
#include <luajit-2.1/lauxlib.h>
#include <luajit-2.1/lualib.h>

static lua_State *vm;
static int current_game, exit_engine, tickPaused, realtime_timer_id, realtime_pending;
static struct { int corenum; } core, *core_def = &core;
static SDL_AtomicInt app_is_active, app_lifecycle_dirty;
static SDL_Mutex *realtimeLock;
static Uint64 now, cost, pump_cost, unlock_cost;
static int fail_tick;
static void unlock_with_delay(SDL_Mutex *mutex)
{
	SDL_UnlockMutex(mutex);
	if (realtime_pending) now += unlock_cost;
}
static int ticks, interrupt_at, frame_active;
static int moved_at, session_at, stopped_at;
static const char *change;
static bool lifecycle_on_pump, real_turn, run_writer;

static bool te4_has_pending_interrupt_event(void)
{
	now += pump_cost;
	if (lifecycle_on_pump) {
		SDL_SetAtomicInt(&app_is_active, 0);
		SDL_SetAtomicInt(&app_lifecycle_dirty, 1);
		SDL_SetAtomicInt(&app_is_active, 1);
	}
	return ticks == interrupt_at;
}

#ifdef TE4_RENDERER_CAPTURE_RUNNER
extern int te4_renderer_capture_configure(int argc, char **argv);
extern int te4_renderer_capture_time_millis(uint64_t *out_millis);
#endif

static int clock_ms(lua_State *L)
{
	now = (Uint64)((Sint64)now + luaL_optinteger(L, 1, 0) * 1000000);
#ifdef TE4_RENDERER_CAPTURE_RUNNER
	uint64_t millis;
	if (te4_renderer_capture_time_millis(&millis)) {
		lua_pushnumber(L, millis);
		return 1;
	}
#endif
	lua_pushinteger(L, now / 1000000);
	return 1;
}
static void *renderer_current_context(void) { return &core; }
static bool te4_renderer_context_is_frame_active(void *ctx) { return ctx && frame_active; }
static int current_redraw_type;
enum { redraw_type_normal };
static bool renderer_redraw_is_reentrant(void) { return frame_active; }
static bool on_tick(void);
static bool te4_query_autoexplore_burst(lua_State *L, lua_Integer *serial, lua_Integer *session)
{
	assert(L == vm);
	*serial = ticks == moved_at ? 1 : 0;
	*session = ticks == session_at ? 2 : 1;
	return ticks != stopped_at;
}
#define SDL_UnlockMutex unlock_with_delay
#define SDL_GetTicksNS() now
#include "mobile_turn_burst.h"
#undef SDL_UnlockMutex
#undef SDL_GetTicksNS

static void run(const char *code)
{
	if (luaL_dostring(vm, code)) {
		fprintf(stderr, "%s\n", lua_tostring(vm, -1));
		abort();
	}
}

static bool on_tick(void)
{
	assert(realtime_pending);
	++ticks;
	now += cost;
	if (ticks == fail_tick) {
		assert(luaL_dostring(vm, "game.level.e_array[2]={energy={value=1000},"
			"act=function() error('tick callback') end}; turn.tick(game)") != 0);
		assert(strstr(lua_tostring(vm, -1), "tick callback"));
		lua_pop(vm, 1);
		return false;
	}
	if (run_writer) run("local co=game.__coroutines.savefilepipe;"
		"if co and save_slice(game,co) then assert(coroutine.resume(co));"
		"if coroutine.status(co)=='dead' then game.__coroutines.savefilepipe=nil end end");
	run(real_turn ? "turn.tick(game)" : "energy.tickLevel(game, game.level)");
	if (ticks == 1 && change) run(change);
	return true;
}

static void setup(void)
{
	luaL_unref(vm, LUA_REGISTRYINDEX, current_game);
	run("config={settings={mobile_ui=true}};"
		"p={energy={value=0}, act=function(_,g) g.paused=true end};"
		"game={level={e_array={p}},player=p,dialogs={},__coroutines={},paused=false,"
		"can_pause=true,energy_per_tick=100,energy_to_act=1000}");
	lua_getglobal(vm, "game");
	current_game = luaL_ref(vm, LUA_REGISTRYINDEX);
	now = ticks = interrupt_at = 0;
	cost = 500000;
	change = NULL;
	real_turn = false;
}

static bool query(struct te4_turn_state *state)
{
	int top = lua_gettop(vm);
	bool result = te4_query_mobile_turn_burst(vm, state);
	assert(lua_gettop(vm) == top);
	return result;
}

static void frame(int expected)
{
	int top = lua_gettop(vm);
	struct te4_turn_state turn;
	bool eligible = query(&turn);
	ticks = 0;
	struct te4_turn_batch batch = te4_begin_turn_batch(vm, eligible ? turn.game : NULL);
	realtime_pending = 1;
	bool ok = eligible ? te4_run_turn_tick(&batch) : on_tick();
	realtime_pending = 0;
	if (eligible && ok) te4_mobile_turn_burst(vm, turn, &batch);
	assert(!active_turn_batch && !save_turn_batch);
	if (ticks != expected) fprintf(stderr, "expected %d ticks, got %d at %llu ns\n", expected, ticks, (unsigned long long)now);
	assert(!realtime_pending && ticks == expected && lua_gettop(vm) == top);
}

static void travel_frame(int expected)
{
	struct te4_turn_batch batch;
	int top = lua_gettop(vm);
	assert(te4_begin_travel_batch(vm, &batch));
	realtime_pending = 1;
	bool ok = te4_run_turn_tick(&batch);
	realtime_pending = 0;
	lua_Integer serial, session;
	if (ok && te4_query_autoexplore_burst(vm, &serial, &session) && !serial && session == 1)
		te4_browser_travel_burst(&batch, serial, session);
	assert(!active_turn_batch && !save_turn_batch && !realtime_pending && lua_gettop(vm) == top);
	if (ticks != expected) fprintf(stderr, "travel expected %d ticks, got %d\n", expected, ticks);
	assert(ticks == expected);
}

static void browser_writer_tests(void)
{
	lua_register(vm, "save_slice", te4_browser_save_slice);
	run("function writer() local t=coroutine.create(function() while true do "
		"writes=writes+1; coroutine.yield() end end); game.__coroutines.savefilepipe=t; return t end;"
		"function begin_write() p.player=true; p.x=3; p.y=7; p.energy.used=true; writes=0; writer() end");
	setup();
	run("begin_write()");
	run_writer = true;
	frame(1); /* a newly queued writer runs before any extra ticks */
	run("assert(writes==1)");
	frame(9);
	run("assert(writes==2 and game.paused); assert(save_slice(game,game.__coroutines.savefilepipe))");

	setup();
	run("begin_write(); assert(coroutine.resume(game.__coroutines.savefilepipe))");
	run_writer = false; /* an unknown coroutine never opted in */
	frame(1);
	ticks = 0;
	travel_frame(1);
	run("assert(writes==1)");

	run_writer = true;
	setup();
	run("begin_write(); assert(coroutine.resume(game.__coroutines.savefilepipe))");
	change = "assert(coroutine.resume(writer()))";
	frame(1); /* replacement, even if the new writer already yielded */
	setup();
	run("begin_write(); game.__coroutines.savefilepipe=coroutine.create(function() coroutine.yield() end);"
		"assert(coroutine.resume(game.__coroutines.savefilepipe))");
	frame(1);
	run("assert(game.__coroutines.savefilepipe==nil)");

	setup();
	run("begin_write(); assert(coroutine.resume(game.__coroutines.savefilepipe));"
		"p.act=function() p.energy.value=p.energy.value-1000 end");
	cost = 0;
	travel_frame(24);
	run("assert(writes==2)");
	cost = 500000;
	ticks = 0;
	travel_frame(14); /* 7 ms total with a yielded writer, still only one resume */
	run("assert(writes==3)");
	change = "game.__coroutines.savefilepipe=nil";
	ticks = 0;
	travel_frame(1);
	run("assert(writes==4)");
	run_writer = false;
}

static void travel_tests(void)
{
	setup();
	cost = 0;
	run("p.act=function() p.energy.value=p.energy.value-1000 end");
	travel_frame(24);
	setup();
	travel_frame(10); /* 5 ms total, including the first 0.5 ms */
	setup();
	cost = 5000000;
	travel_frame(1);
	setup();
	moved_at = 1;
	travel_frame(1);
	setup();
	moved_at = 4;
	travel_frame(4);
	moved_at = 0;
	setup();
	session_at = 3;
	travel_frame(3);
	session_at = 0;
	setup();
	stopped_at = 2;
	travel_frame(2);
	stopped_at = 0;
	setup();
	interrupt_at = 5;
	travel_frame(5);
	setup();
	lifecycle_on_pump = true;
	travel_frame(1);
	lifecycle_on_pump = false;
	SDL_SetAtomicInt(&app_lifecycle_dirty, 0);
	setup();
	unlock_cost = 4500000;
	travel_frame(1);
	unlock_cost = 0;
	setup();
	real_turn = true;
	run("full_turn()");
	fail_tick = 3;
	travel_frame(3);
	fail_tick = 0;
}

/* The first sweep takes 6 or 10 ms. Each following sweep has the same
 * ordered workers, with a pause on the player's third opportunity. */
static void short_workers(int fps, bool shared)
{
	setup();
	real_turn = true;
	cost = 0;
	int count = fps == 60 ? 10 : 6;
	lua_pushinteger(vm, fps);
	lua_setglobal(vm, "fps");
	run("full_turn(); config.settings.display_fps=fps; p.energy.value=700;"
		"trace=''; acts=0; p.act=function(_,g) acts=acts+1; g.paused=true end;"
		"for i=1,(fps==60 and 10 or 6) do local id=string.char(64+i);"
		"table.insert(game.level.e_array,{energy={value=1000},act=function() "
		"trace=trace..id; clock_ms(1) end}) end");
	frame(2);
	assert(now == (Uint64)(shared ? 12 : 2 * count) * 1000000);
	if (shared) run("assert(not game._slice_ctx)");
	if (shared && fps == 60) {
		run("assert(game._tick_time_sliced and game.level.last_iteration.i==3 and "
			"game.turn==1 and p.energy.value==900 and acts==0)");
		frame(1); /* Predicted player action stops the burst after the tail. */
		frame(1);
	} else {
		run("assert(game.turn==2 and p.energy.value==900 and acts==0)");
		frame(1);
	}
	run("assert(trace==string.rep(fps==60 and 'ABCDEFGHIJ' or 'ABCDEF',2));"
		"assert(game.turn==3 and acts==1 and game.paused and p.energy.value==1000 "
		"and not game._tick_time_sliced and not game._tick_slice_state)");
}

static void high_refresh_sweeps(void)
{
	/* The first sweep finishes with one indivisible worker. The second has
	 * enough 1 ms entities to expose both the per-tick and batch limits. */
	static const struct {
		int first_fps, next_fps, spent, allowed;
		bool skip_first_claim;
	} cases[] = {
		{90, 90, 2, 8, false}, {120, 120, 6, 6, false},
		{90, 120, 8, 4, false}, {120, 90, 11, 1, false},
		{120, 120, 12, 0, false}, {120, 60, 2, 10, false},
		{60, 90, 2, 8, false}, {60, 120, 8, 4, false},
		{120, 120, 11, 1, true}, {60, 60, 6, 6, false}
	};
	for (size_t i = 0; i < SDL_arraysize(cases); ++i) {
		setup();
		real_turn = true;
		cost = 0;
		lua_pushinteger(vm, cases[i].first_fps);
		lua_setglobal(vm, "first_fps");
		lua_pushinteger(vm, cases[i].next_fps);
		lua_setglobal(vm, "next_fps");
		lua_pushinteger(vm, cases[i].spent);
		lua_setglobal(vm, "spent");
		run("full_turn(); config.settings.display_fps=first_fps; game.level.e_array={p,worker(spent)}");
		if (cases[i].skip_first_claim) run("game._tick_slice_disabled=true");
		change = "game._tick_slice_disabled=nil; config.settings.display_fps=next_fps;"
			"game.level.e_array={p}; for i=1,13 do game.level.e_array[i+1]=worker(1) end";
		frame(cases[i].allowed ? 2 : 1);
		assert(now == (Uint64)(cases[i].spent + cases[i].allowed) * 1000000);
		lua_pushinteger(vm, cases[i].allowed);
		lua_setglobal(vm, "allowed");
		run("assert(game.turn==1 and not game._slice_ctx);"
			"if allowed==0 then assert(not game._tick_time_sliced and p.energy.value==100) "
			"else assert(game._tick_time_sliced and game.level.last_iteration.i==allowed+1 "
			"and p.energy.value==200); assert(game:finishPendingTickTimeSlice());"
			"assert(game.turn==2 and p.energy.value==200 and clock_ms()==spent+13) end");
	}

	/* Preamble time counts towards admission but does not shorten the
	 * first high-refresh Lua slice. A normal 60 Hz slice still shares it. */
	for (int fps = 60; fps <= 120; fps += 30) {
		setup();
		real_turn = true;
		cost = 8000000;
		lua_pushinteger(vm, fps);
		lua_setglobal(vm, "fps");
		run("full_turn(); config.settings.display_fps=fps;"
			"for i=1,10 do game.level.e_array[i+1]=worker(1) end");
		frame(1);
		assert(now == (fps == 60 ? 12000000 : 16000000));
		run("assert(game._tick_time_sliced and game.turn==0 and p.energy.value==100 "
			"and game.level.last_iteration.i==(fps==60 and 5 or 9))");
	}

	/* A worker admitted with 1 ms remaining finishes atomically. */
	setup();
	real_turn = true;
	cost = 0;
	run("full_turn(); game.level.e_array={p,worker(11)}");
	change = "game.level.e_array={p,worker(5),worker(1)}";
	frame(2);
	assert(now == 16000000);
	run("assert(game._tick_time_sliced and game.level.last_iteration.i==2 "
		"and game.turn==1 and p.energy.value==200)");
}

static void budget_edges(void)
{
	high_refresh_sweeps();
#ifdef TE4_RENDERER_CAPTURE_RUNNER
	/* The real runner supplies virtual zero even before its first redraw.
	 * A frozen clock must leave the native 12 ms legacy cap untouched. */
	char *args[] = { "burst-test", "--renderer-capture-png", "unused.png",
		"--renderer-capture-fixed-keyframes-per-redraw", "1", NULL };
	assert(te4_renderer_capture_configure(5, args) == 0);
	setup();
	real_turn = true;
	run("full_turn(); game.energy_per_tick=1");
	cost = 1000000;
	frame(12);
	run("assert(clock_ms()==0 and game.turn==12 and game._slice_ctx.budget_ms==8)");
	assert(te4_renderer_capture_configure(3, args) == 0);
	short_workers(120, true); /* Realtime capture still shares the budget. */
	assert(te4_renderer_capture_configure(1, args) == 0);
	short_workers(120, true);
#endif
	/* A cheap complete sweep every millisecond must stop at the negotiated
	 * limit even if no individual entity requested a yield. */
	for (int i = 0; i < 4; ++i) {
		setup();
		real_turn = true;
		run("full_turn(); game.energy_per_tick=1");
		cost = 1000000;
		if (i == 1) run("config.settings.display_fps=60");
		if (i == 2) run("savefile_pipe={_bg_checkpoint_mode=true}");
		if (i == 3) run("game._tick_slice_disabled=true");
		frame(12);
		run("savefile_pipe=nil; assert(not game._slice_ctx)");
	}
	for (int i = 0; i < 4; ++i) {
		setup();
		real_turn = true;
		run("full_turn()");
		cost = 11000000;
		pump_cost = i == 0 ? 1000000 : 0;
		unlock_cost = i == 1 ? 1000000 : i == 2 ? 999999 : 0;
		if (i == 3) change = "clock_ms(-1)";
		frame(i == 2 ? 2 : 1);
		pump_cost = unlock_cost = 0;
	}
	/* Expiry inside the callback still allows exactly one atomic entity.
	 * The synchronous drain then completes the same sweep without a claim. */
	setup();
	real_turn = true;
	cost = 12000000;
	run("full_turn(); game.level.e_array={p,worker(3),worker(4)}");
	frame(1);
	assert(now == 12000000);
	run("assert(game._tick_time_sliced and game.level.last_iteration.i==1 and not game._slice_ctx);"
		"assert(game:finishPendingTickTimeSlice()); assert(game.turn==1 and p.energy.value==100 "
		"and not game._tick_time_sliced and not game.level.last_iteration)");
	assert(now == 19000000);
	/* An admitted extra tick may reach the deadline in its own preamble. */
	setup();
	real_turn = true;
	cost = 6000000;
	run("full_turn()");
	change = "game.level.e_array={p,worker(2)}";
	frame(2);
	assert(now == 12000000);
	run("assert(game._tick_time_sliced and game.level.last_iteration.i==1 "
		"and game.turn==1 and p.energy.value==200)");
	/* A full-energy pause takes priority over an expired budget. */
	setup();
	real_turn = true;
	cost = 13000000;
	run("full_turn(); p.energy.value=900; game.level.e_array={p,worker(1)}");
	frame(1);
	run("assert(game.paused and not game._tick_time_sliced and game.turn==1 and "
		"p.energy.value==1000 and game.level.last_iteration.i==1)");

	/* The second sweep exhausts the batch at the sublevel entrance. Resume
	 * the replacement level once, without a second main-level energy gain. */
	setup();
	real_turn = true;
	cost = 0;
	run("full_turn(); main=game.level; main.e_array={p,worker(6)};"
		"main.sublevels.side={e_array={worker(0)}}");
	frame(2);
	run("assert(game.level==main and game._tick_slice_state.phase=='sub' and "
		"not game._tick_slice_state.sub_resuming and game.turn==1 and p.energy.value==200);"
		"main.sublevels.side={e_array={worker(2)}}");
	interrupt_at = 1;
	frame(1);
	assert(now == 14000000);
	run("assert(game.level==main and not game._tick_slice_state and game.turn==2 "
		"and p.energy.value==200 and not game._tick_in_progress)");

	for (fail_tick = 1; fail_tick <= 2; ++fail_tick) {
		setup();
		real_turn = true;
		run("full_turn()");
		frame(fail_tick);
		run("assert(not game._tick_in_progress and not core.game._mobileTurnRemainingMs(game,8))");
	}
	fail_tick = 0;

	/* Simulate invalid callbacks before the genuine claim. */
	setup();
	struct te4_turn_state turn;
	assert(query(&turn));
	struct te4_turn_batch batch = te4_begin_turn_batch(vm, turn.game);
	active_turn_batch = &batch;
	run("claim=core.game._mobileTurnRemainingMs; assert(not claim(game,8));"
		"game._tick_in_progress=2; assert(not claim(game,8)); game._tick_in_progress=1;"
		"assert(not claim({},8) and not claim(game,0) and not claim(game,0/0));"
		"coroutine.wrap(function() assert(not claim(game,8)) end)()");
	/* Neither user nor savefile screenshots may consume the normal claim. */
	for (current_redraw_type = 1; current_redraw_type <= 2; ++current_redraw_type)
		run("assert(not claim(game,8))");
	current_redraw_type = redraw_type_normal;
	frame_active = 1;
	run("assert(not claim(game,8))");
	frame_active = 0;
	SDL_SetAtomicInt(&app_lifecycle_dirty, 1);
	run("assert(not claim(game,8))");
	SDL_SetAtomicInt(&app_lifecycle_dirty, 0);
	assert(!batch.negotiated);
	now = 7500000;
	run("assert(claim(game,8)==8 and not claim(game,12))");
	assert(!active_turn_batch && batch.budget == 12000000);
	batch.extra = true;
	active_turn_batch = &batch;
	now = 11500000;
	run("assert(claim(game,8)==0.5 and not claim(game,12))");
	active_turn_batch = &batch;
	now = 12000000;
	run("assert(claim(game,12)==0)");
	assert(!active_turn_batch && !batch.budget);
	batch = te4_begin_turn_batch(vm, turn.game);
	active_turn_batch = &batch;
	--now;
	run("assert(claim(game,8)==0 and not claim(game,8))");
	assert(!active_turn_batch && !batch.budget);
}

static lua_Alloc allocator;
static int allocations;
static void *count_alloc(void *ud, void *ptr, size_t old, size_t size)
{
	if (size) ++allocations;
	return allocator(ud, ptr, old, size);
}

int main(void)
{
	assert(SDL_Init(SDL_INIT_EVENTS));
	realtimeLock = SDL_CreateMutex();
	assert(realtimeLock);
	SDL_SetAtomicInt(&app_is_active, 1);
	vm = luaL_newstate();
	luaL_openlibs(vm);
	current_game = LUA_NOREF;
	lua_register(vm, "clock_ms", clock_ms);
	run("package.path='game/engines/default/?.lua;game/thirdparty/?.lua;'..package.path;"
		"engine={Game={tick=function() end}}; package.loaded['engine.Game']=engine.Game;"
		"energy=require('engine.GameEnergyBased'); turn=require('engine.GameTurnBased');"
		"util={isMobileUI=function() return true end}; core={game={getTime=clock_ms}};"
		"function full_turn() game.turn=0; game.entities={}; game.level.sublevels={};"
		"config.settings.display_fps=120; setmetatable(game,{__index=energy}) end");
	te4_init_mobile_turn_keys(vm);
	lua_pushinteger(vm, 42);
	struct te4_turn_state turn;
	assert(!query(&turn));
	run("saved_claim=core.game._mobileTurnRemainingMs; core.game._mobileTurnRemainingMs=nil");
	for (int fps = 60; fps <= 120; fps += 30) short_workers(fps, false);
	run("core.game._mobileTurnRemainingMs=saved_claim");
	for (int fps = 60; fps <= 120; fps += 30) short_workers(fps, true);
	setup();
	frame(10);
	run("assert(game.paused and p.energy.value==1000)");
	setup();
	/* Finish the suspended sweep behind the player, then ten full sweeps. */
	real_turn = true;
	run("full_turn(); local function actor() return {energy={value=0},act=function() end} end;"
		"mob1=actor(); proj=actor(); summon=actor(); game.level.e_array={mob1,p,proj,summon};"
		"game.level.last_iteration={i=2,e=p}");
	frame(11);
	run("assert(game.paused and game.turn==11 and p.energy.value==1000);"
		"assert(mob1.energy.value==1000 and proj.energy.value==1000 and summon.energy.value==1000)");
	setup();
	/* A real 8 ms yield followed by a 2 ms tail and another 8 ms yield. */
	real_turn = true;
	cost = 0;
	run("full_turn(); function worker(ms) return {energy={value=1000},"
		"act=function() clock_ms(ms) end} end; game.level.e_array={p,worker(8),worker(2)}");
	frame(1);
	assert(now == 8000000);
	run("assert(game._tick_time_sliced and game.turn==0 and p.energy.value==100)");
	frame(2);
	assert(now == 18000000);
	run("assert(game._tick_time_sliced and game.turn==1 and p.energy.value==200)");
	budget_edges();
	setup();
	run("game._tick_time_sliced=true");
	frame(1);
	setup();
	run("game._tick_time_sliced=true");
	change = "game._tick_time_sliced=nil; p.energy.value=0";
	frame(11);
	setup();
	change = "p.energy.value=0";
	frame(1);
	/* Exercise both action guards independently as well as together. */
	for (int i = 0; i < 2; ++i) {
		setup();
		run("p_acts=0; p.turn_procs={}; p.global_speed=2; p.energy={value=800,mod=1};"
			"p.act=function(self) p_acts=p_acts+1; self.energy.value=self.energy.value-150 end");
		if (i) run("local act=p.act; p.act=function(self) self.turn_procs={}; act(self) end");
		frame(1);
		run("assert(p_acts==1 and p.energy.value==850 and not game.paused)");
	}
	setup();
	change = "p.turn_procs={}";
	frame(1);
	setup();
	now = 1000000;
	cost = 0;
	change = "clock_ms(-1)";
	frame(1);
	setup();
	SDL_SetAtomicInt(&app_lifecycle_dirty, 1);
	frame(1);
	SDL_SetAtomicInt(&app_lifecycle_dirty, 0);
	setup();
	lifecycle_on_pump = true;
	frame(1);
	lifecycle_on_pump = false;
	SDL_SetAtomicInt(&app_lifecycle_dirty, 0);
	setup();
	cost = 3000000;
	frame(4);
	setup();
	cost = 12000000;
	frame(1);
	setup();
	run("game.energy_per_tick=1");
	frame(12);
	setup();
	interrupt_at = 3;
	frame(3);
	setup();
	interrupt_at = 1;
	frame(1);
	setup();
	realtime_timer_id = 1;
	frame(1);
	realtime_timer_id = 0;
	setup();
	frame_active = 1;
	frame(1);
	frame_active = 0;
	setup();
	SDL_Event resize = { .type = SDL_EVENT_WINDOW_RESIZED };
	assert(SDL_PushEvent(&resize));
	frame(1);
	SDL_FlushEvent(resize.type);
	setup();
	SDL_SetAtomicInt(&app_is_active, 0);
	frame(1);
	SDL_SetAtomicInt(&app_is_active, 1);
	setup();
	core.corenum = 1;
	frame(1);
	core.corenum = 0;
	setup();
	tickPaused = 1;
	frame(1);
	tickPaused = 0;
	setup();
	exit_engine = 1;
	frame(1);
	exit_engine = 0;

	/* Even if the regular tick clears an active mode, do not enter a
	 * normal burst on the same frame as its final step. */
	const char *modes[] = {
		"p.running={}", "p.resting={}", "p.running={explore=true}",
		"p.resting={rest_before_explore_auto=true}"
	};
	for (size_t i = 0; i < SDL_arraysize(modes); ++i) {
		setup();
		run(modes[i]);
		change = "p.running=nil; p.resting=nil; game._tick_time_sliced=nil";
		frame(1);
	}

	const char *stops[] = {
		"game._tick_time_sliced=true", "game.dialogs[1]={}", "p.dead=true",
		"game.level={}", "game.player={energy={value=100}}", "game.paused=true",
		"p.running={}", "p.resting={}", "p.running={explore=true}",
		"p.resting={rest_before_explore_auto=true}", "p.energy.value=-10",
		"config.settings.mobile_ui=false"
	};
	for (size_t i = 0; i < SDL_arraysize(stops); ++i) {
		setup();
		change = stops[i];
		frame(1);
	}
	const char *invalid[] = {
		"config=false", "config.settings=nil", "config.settings.mobile_ui=1",
		"game.paused=nil", "game.paused=0", "game.dialogs=false", "game.level=nil",
		"game.player=1", "p.energy=false", "p.energy.value='0'", "game.energy_to_act=nil",
		"game.paused=nil; setmetatable(game,{__index=function() error('indexed') end})"
	};
	for (size_t i = 0; i < SDL_arraysize(invalid); ++i) {
		setup();
		run(invalid[i]);
		assert(!query(&turn));
	}
	setup();
	turn_mobile_default = false;
	run("config.settings.mobile_ui=nil");
	frame(1);
	turn_mobile_default = true;
	assert(query(&turn));
	run("config.settings.mobile_ui=false");
	assert(!query(&turn));
	/* Manual browser recovery used to share the exploration loop. Check
	 * both input modes and forced movement without changing its counters. */
	turn_browser = true;
	travel_tests();
	browser_writer_tests();
	const char *guards[] = {
		"game.creating_player=true", "game.target_co={}", "game.target_mode='exclusive'",
		"game.__coroutines.savefilepipe={}", "p.energy.used=false", "p.player=false",
		"p.dead=true", "game.paused=true", "game.dialogs[1]={}", "p.running={}",
		"p.resting={}", "p.energy.value=1000"
	};
	for (int mobile = 0; mobile < 2; ++mobile) {
		const char *web = "p.player=true; p.x=3; p.y=7; p.energy.used=true; game.__coroutines={}";
		setup();
		run(web);
		if (!mobile) run("config.settings.mobile_ui=false");
		frame(10);
		run("assert(game.paused and p.energy.value==1000 and p._autoexplore_move_serial==nil)");
		for (size_t i = 0; i < SDL_arraysize(guards); ++i) {
			setup();
			run(web);
			if (!mobile) run("config.settings.mobile_ui=false");
			change = guards[i];
			frame(1);
			assert(!query(&turn));
		}
		setup();
		run(web);
		if (!mobile) run("config.settings.mobile_ui=false");
		change = "p.x=p.x+1";
		frame(1);
	}
	turn_browser = false;
	setup();
	run("setmetatable(p,{__index=function() error('indexed') end})");
	while (lua_gettop(vm) < 32) lua_pushinteger(vm, 42);
	assert(lua_gettop(vm) == 32);
	void *ud;
	allocator = lua_getallocf(vm, &ud);
	lua_setallocf(vm, count_alloc, ud);
	for (int i = 0; i < 1000; ++i) assert(query(&turn));
	lua_setallocf(vm, allocator, ud);
	assert(!allocations && lua_tointeger(vm, -1) == 42);
	lua_close(vm);
	SDL_DestroyMutex(realtimeLock);
	SDL_Quit();
	puts("Mobile turn burst passed");
	return 0;
}
