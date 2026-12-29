# Renderer compatibility contracts

Source contract identifiers and definitions used by tests/renderer/fixtures.json.

| ID | Contract |
| --- | --- |
| LC-FR-01 | At the start of each frame, window color and depth are cleared and the model transform resets to identity. |
| LC-FR-02 | Normal frames present after Lua display and the mouse-drag image; screenshot frames read back the backbuffer result without swapping first. |
| LC-FR-03 | High-level screen coordinates have a top-left origin, +X right, and +Y down; Lua scissor parameters follow the same convention. |
| LC-FR-04 | High-level UV origin is defined as top-left; historical orientation differences between legacy FBOs and uploaded textures are preserved via view transforms. |
| LC-FR-05 | The call order of draw/upload/target/callback/readback operations is observable and must not be reordered across barriers. |
| LC-FR-06 | Restarting a render pass must not lose logical shader, uniform, texture, sampler, blend, matrix, viewport, or scissor state. |
| LC-FR-07 | `forceRedrawForScreenshot(for_savefile)` exposes the correct redraw type during display and does not present; savefile screenshots temporarily render with gamma=1 and restore afterward, whereas normal user screenshots apply the current gamma correction to RGB output. |
| LC-FR-08 | Every frame starts with window target / full viewport / identity / default shader / white / Normal blend / depth+scissor disabled / empty logical units; public state persists within a frame until modified, and relying on unbalanced state leaking across frames is unsupported. |
| LC-FR-09 | The first two values returned by `core.display.size()` are `window_extent / screen_zoom`; absolute window coordinates for mouse/pen enter Lua with the same zoom scaling; the fifth and sixth values continue to represent the restorable window extent. |
| LC-FR-10 | Window/event extent, drawable pixel extent, and engine logical extent must be tracked separately; window draw/viewport/scissor apply `screen_zoom × pixel_density_xy` exactly once, and offscreen targets do not inherit window density. |
| LC-FR-11 | Finger `x`/`y`/`dx`/`dy` remain in the normalized coordinate domain and are not multiplied by window/drawable extent; legacy Lua callbacks strictly preserve dividing `x`/`y` by `screen_zoom` while not dividing `dx`/`dy`. Any future raw-normalized v2 API must use a new entry point rather than silently altering legacy callbacks. |
| LC-FR-12 | SDL3 no longer provides SDL2 gesture events; if legacy `receiveTouchGesture` enters support scope, GestureAdapter must deliver equivalent Lua callbacks derived from the finger stream. |
| LC-FR-13 | Both endpoints of a logical→pixel rect use the same deterministic quantizer; X and Y scales are computed independently, and the full target rect covers the drawable extent exactly. |
| LC-FR-14 | The outermost `core.wait.enable` freezes the last presented window image after the caller completes a forced redraw; default `drawLastFrame` continuously replays that snapshot at the screen extent from that time, nested enables do not replace it, and after the outermost `disable` the snapshot is no longer drawable. Backend choice, swapchain/front/back semantics, and the snapshot Texture are never exposed to Lua. |
| LC-FR-15 | Each logical frame consumes a single atomic window target `{extent, signature, generation}`. Invalidation before the first backend command must cancel the frame and allow retrying before Lua display; invalidation after an upload/pass/draw/readback prefix has already been emitted must make the Context terminal, forbidding mixing old and new targets, native fallback, or present within the same frame. |
| LC-SH-01 | `.lua` descriptors and `.frag`/`.vert` sources continue to be loaded dynamically on demand; addons may continue supplying GLSL. |
| LC-SH-02 | Fragment-only programs receive a compatible vertex stage equivalent to the legacy fixed pipeline. |
| LC-SH-03 | Lua entry points `newShader`/`newProgram`/`attach`/`detach`/`compile`/`clone`/`use` are preserved or forwarded by an equivalent facade. |
| LC-SH-04 | `paramNumber{,2,3,4}`, array forms, `paramTexture`, reset parameters, and `setUniform` work by logical name and type. |
| LC-SH-05 | Uniforms declared in the manifest generate stable `uni<Name>` methods; backend optimization does not affect whether a method exists. |
| LC-SH-06 | The same logical uniform can write to both vertex and fragment stage targets. |
| LC-SH-07 | Declared but optimized-out uniforms, as well as unknown names passed to generic `param*`/`setUniform(name,...)`, are no-ops (debug builds may warn). Dynamic `uni<Name>` methods are generated strictly from manifest declarations and never vary with backend optimizers. |
| LC-SH-08 | `tick`, `displayColor`, `mapCoord`, `texSize`, and `texCoord` receive the exact values supplied by each existing draw call site. |
| LC-SH-09 | Manual `use(true)` selects the logical shader for subsequent draws and `use(false)` restores no custom shader; renderer-assisted use overlays per-draw builtin/reset values, and explicit draw-local Shader overrides do not clobber manual active state. |
| LC-SH-10 | `clone()` shares the immutable program artifact while each clone maintains independent parameter and reset/default state. |
| LC-SH-11 | Both 2D and 3D samplers are supported; sampler logical names map to texture units, which then resolve to Texture/Sampler pairs. |
| LC-SH-12 | Shader compilation failure must not crash a release process; diagnostics point to the original addon source, and degradation is no worse than the current "shader unavailable" behavior. |
| LC-SH-13 | `require_shader`, `require_kind`, `core.shader.active/allow`, and safe-mode query entry points are preserved, returning equivalent logical capabilities of the T-Engine profile/backend without exposing GL extensions. |
| LC-SH-14 | Missing descriptors continue to use the existing fallback descriptor strategy; delay-load and permanent caches may change implementation, but must not alter availability when an object is first used. |
| LC-SH-15 | The `gl_FragCoord` compatibility shim operates in the current render target's pixel space—not Lua engine logical space and not hard-wired to window dimensions. |
| LC-SH-16 | Vertex `gl_FrontColor` writes to an explicit smooth color varying; fragment `gl_Color` reads the same stage-interface location, with `map/default.vert` serving as the ABI fixture. |
| LC-TX-01 | `Surface` holds CPU pixels; `glTexture()` or an equivalent entry point explicitly creates a Texture and continues returning the size/ratio values callers expect. |
| LC-TX-02 | Pixels in `Surface:updateTexture(texture)` are snapshotted at call time; subsequent mutation or release of the Surface does not affect queued uploads. |
| LC-TX-03 | `Texture:bind(unit,is3d)` updates the logical texture unit; native active texture units are never exposed to Lua. |
| LC-TX-04 | Multiple shader samplers may read the same logical unit; the same Texture/Sampler may appear in multiple shader bindings. |
| LC-TX-05 | Units 0 and 1, 2D/3D dimensions, independent min/mag filters, and repeat/clamp-to-edge required by tracked core content must be expressible; `glTexture(nearest=true)` changes only the mag filter. Web's legacy `GL_CLAMP` must be normalized or compatibility-lowered after edge golden verification. |
| LC-TX-06 | Ordinary 2D Textures created from Surfaces support sampled+upload+readback to back the public `toSurface`/`generateSDM` APIs; FBO attachments support color-target+sampled+readback. |
| LC-TX-07 | Current assets are interpreted as linear UNORM with straight alpha; migration does not implicitly apply sRGB or premultiplication. |
| LC-TX-08 | `Texture:toSurface()`, readbacks required by SDM/outline, and Lua `close`/`__gc` behavior are preserved; actual GPU destruction may be deferred. |
| LC-TX-09 | Cropping, UVs, colors, and highlight results of `toScreen`/`toScreenFull`/`toScreenPrecise`/`toScreenHighlightHex` are preserved; internally all are lowered to triangle draws. |
| LC-TX-10 | Surface/Web uploads explicitly handle source format, row pitch, and slice pitch; BGRA or non-tightly-packed rows must not cause channel swaps or row misalignment. |
| LC-TX-11 | `Surface:glTexture()` continues returning the next power-of-two padded extent and ratios to Lua, and compatibility `Texture:toSurface()` also preserves that observable allocation extent; if physical Textures use exact dimensions, `TextureView`/readback padding must emulate those virtual values and UVs. |
| LC-TX-12 | UV scale/bias is resolved per sampler/`TextureView`; simultaneously sampling CPU Textures and render-target Textures applies each view's transform independently, with no global Y flip. |
| LC-TX-13 | `Surface:toScreenWithTexture(texture,...)` snapshots/uploads the Surface and then draws that Texture within the same logical call; the draw must observe that upload. When the companion cannot be resolved, both upload and draw remain on the native path so stale Renderer pixels are never mixed in. |
| LC-ST-01 | Normal=`SRC_ALPHA`/`ONE_MINUS_SRC_ALPHA`, using this factor pair and ADD operation for both color and alpha. |
| LC-ST-02 | Shiny=`SRC_ALPHA`/`ONE`; Additive=`ONE`/`ONE`; Mixed=`ONE`/`ONE_MINUS_SRC_ALPHA`; each pair applies to both color and alpha with ADD operation; Replace=blend disabled. |
| LC-ST-03 | `glTranslate`/`glRotate` preserve OpenGL-compatible model-matrix multiplication order. |
| LC-ST-04 | `glScale(x,y,z)` is equivalent to push followed by scale; zero-argument `glScale()` is equivalent to pop. |
| LC-ST-05 | `glMatrix(true/false)`, `glPush`/`glPop`/`glIdentity` preserve stack semantics; unbalanced stacks emit clear diagnostics in debug builds. |
| LC-ST-06 | `glDepthTest(true/false)` selects depth disabled or `LEQUAL` + depth write; ordinary 2D paths disable depth by default, and the window target clears depth every frame. |
| LC-ST-07 | `glScissor(true,x,y,w,h)` accepts top-left logical coordinates and the backend performs native coordinate conversion; `false` disables scissor. |
| LC-ST-08 | Current color is part of the draw snapshot and does not rely on native global state across passes. |
| LC-RT-01 | The initial equivalent of `newFBO(w,h)` is a single RGBA color target with no implicit depth attachment. |
| LC-RT-02 | `FBO:use(true, color?)` switches to the target, sets a target-sized viewport / top-left local coordinates / identity model matrix, and immediately clears it. |
| LC-RT-03 | `FBO:use(false,parent?)` restores the window or the specified parent target without clearing the restored target. |
| LC-RT-04 | `FBO:toScreen` samples using the legacy UV orientation; `allowblend=false` overwrites, while `true` uses Normal alpha blend. |
| LC-RT-05 | `postEffects` ping-pongs strictly in the supplied order, clearing and disabling blending at each step, and writes the final step into the given final target. |
| LC-RT-06 | Target results can be sampled by subsequent draws; the planner must establish render-to-sample ordering. |
| LC-RT-07 | `FBO:png()`, window screenshots, and Texture readbacks synchronously return CPU data in the legacy orientation; FBO PNG retains the current RGB (without alpha) output contract. |
| LC-RT-08 | Synchronous readback inside an active frame submits and waits for the command prefix, leaving logical target/matrix/shader/uniform/binding/state unchanged on return and resuming the pass with LOAD; out-of-frame calls use an internal observation transaction that neither clears nor presents the window, completing before returning to Lua. |
| LC-RT-09 | On a target with no depth attachment, requested depth may remain enabled, but effective depth test/write is disabled; no depth attachment may be added implicitly. |
| LC-GE-01 | Visual output and winding of quads, partial quads, textured quads, custom VOs, triangle fans, and spheres are preserved; v1 spheres match 64×64, smooth normals/UVs, and no culling, while internally everything may lower to triangles. |
| LC-MP-01 | Map's z/y/x traversal, object overdraw order, seen/minimap updates, and callback insertion positions are preserved. |
| LC-MP-02 | Before a Map object display callback, the current batch is submitted to the CommandStream; draws produced by the callback are inserted in place, after which Map resumes. |
| LC-MP-03 | Each layer's z-callback runs after all draws for that layer and before the next layer, and may issue arbitrary Lua drawing. |
| LC-MP-04 | Existing 6/8-argument forms of object callbacks, the `(z, nb_keyframes, fbo)` form of z-callbacks, and optional boolean return values continue to be accepted; booleans serve only as compatibility hints and must not leak backend array state. |
| LC-MP-05 | `mapObjectsToTexture(w,h,...)` renders into a transparent transient target, preserving MapObject order, dimensions, and historical orientation, and restores the parent target. |
| LC-MP-06 | The Texture returned by `mapObjectsToTexture()` can be sampled immediately or passed to `toSurface()`; the latter synchronously observes the just-completed result per LC-RT-08. |
| LC-PT-01 | Particle's four blend modes, transforms, texture 0, optional main-FBO texture 1, and shader builtins are preserved. |
| LC-PT-02 | Particle draws consume a consistent vertex/color/UV snapshot taken under the lock, preventing thread tearing or use-after-free. |
| LC-PT-03 | Ordering of `fboalter` deferred points and `drawAlterings` relative to other draws is preserved; historical LIFO popping from the linked-list head within a consumption window is frozen by R11c2g. |
| LC-WB-01 | Web content updates Textures as CPU pixels; Lua WebView sizing, drawing, and update timing do not change across backends. |
| LC-WB-02 | Unsubmitted paints for the same Web Texture may coalesce into the newest complete frame; after close/shutdown, pending frames from stale generations must neither upload nor extend resource lifetimes. |
| LC-NS-01 | `makeTexture2D`, `makeTexture2DStack`, and `makeTexture3D` continue returning RGB8, repeat, linear resources usable with legacy Texture APIs; shader-disabled and failure return behaviors are preserved. |
