package org.te4.tome4;

import android.app.AlertDialog;
import android.content.ClipData;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.res.AssetFileDescriptor;
import android.content.res.Configuration;
import android.database.Cursor;
import android.graphics.Insets;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.StatFs;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;
import android.system.ErrnoException;
import android.system.Os;
import android.view.Display;
import android.view.DisplayCutout;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;
import android.window.OnBackInvokedCallback;
import android.window.OnBackInvokedDispatcher;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import org.libsdl.app.SDLActivity;
import org.te4.tome4.SaveImportFlow.Page;
import org.te4.tome4.SaveImportFlow.Step;

public class TE4Activity extends SDLActivity {
    private static final int REQ_IMPORT_SAVES = 49000;
    private static final int REQ_IMPORT_ADDONS = 48002;
    private static final int REQ_IMPORT_PATCH = 48003;
    private static final int REQ_IMPORT_ASSETS_PAK = 48004;
    private static final int REQ_SAVE_EXPORT_DOCUMENT = 48005;
    private static final String STATE_CRASH_RECEIPT = "te4_crash_receipt";
    private byte[] pendingCrashReceipt;
    private static final String STATE_EXPORT_REQUEST = "te4_export_request";
    private final DiagnosticLogManager.DocumentRequests documents =
            new DiagnosticLogManager.DocumentRequests(REQ_SAVE_EXPORT_DOCUMENT, REQ_IMPORT_SAVES);
    private static final long ASSETS_IMPORT_FREE_SPACE_MARGIN_BYTES = 64L * 1024L * 1024L;
    private static final String STATE_PENDING_PICKER_TOKEN = "te4_pending_picker_token";
    private static final String STATE_PENDING_ADDON_PICKER_TOKEN = "te4_pending_addon_picker_token";
    private static final String STATE_PENDING_PATCH_PICKER_TOKEN = "te4_pending_patch_picker_token";
    private static final String STATE_PENDING_ASSETS_PICKER_TOKEN = "te4_pending_assets_picker_token";
    private static final String STATE_PENDING_EXPORT_FILE = "te4_pending_export_file";
    private static final String STATE_PENDING_EXPORT_NAME = "te4_pending_export_name";
    private static final String STATE_PENDING_EXPORT_KIND = "te4_pending_export_kind";
    private static final AtomicBoolean EXPORT_UI_ACTIVE = new AtomicBoolean(false);
    // Process-level serialized coordinator for save import/rollback, addon import/delete, and patch/assets I/O.
    private static final ExecutorService SAVE_IMPORT_EXECUTOR = Executors.newSingleThreadExecutor();
    private static final AtomicLong SAVE_IMPORT_ACTIVE_TOKEN = new AtomicLong(0L);
    private static final SaveImportFlow SAVE_FLOW = new SaveImportFlow(SAVE_IMPORT_ACTIVE_TOKEN);
    private static final android.os.Handler MAIN = new android.os.Handler(android.os.Looper.getMainLooper());
    private static final SaveStartup SAVE_STARTUP =
            new SaveStartup(SAVE_IMPORT_EXECUTOR, SAVE_FLOW, TE4Activity::postStartupState);
    private static boolean surfaceReleased;
    private static boolean preGameRecreation;
    private TextView startupProgress;
    private boolean progressScheduled;
    private static final AtomicLong ADDON_IMPORT_NEXT_TOKEN = new AtomicLong(1L);
    private static final AtomicLong ADDON_IMPORT_ACTIVE_TOKEN = new AtomicLong(0L);
    private static final AtomicLong PATCH_IMPORT_NEXT_TOKEN = new AtomicLong(1L);
    private static final AtomicLong PATCH_IMPORT_ACTIVE_TOKEN = new AtomicLong(0L);
    private static final AtomicLong ADDON_IMPORT_GENERATION = new AtomicLong(0L);
    private static final Object ADDON_FILE_IO_LOCK = new Object();
    private enum StartupGateReason {
        NONE,
        SAVE_CHECK,
        SAVE_RESULT,
        RECOVERY_FAILED,
        ROLLBACK_GATE,
        CODE_PAK_FAILED,
        MISSING_BASE_ASSETS,
        PATCH_ACTIVATION
    }

    private static final Object PATCH_STATE_LOCK = new Object();
    private static StartupActivationState startupActivationState = StartupActivationState.NOT_STARTED;
    private static volatile PatchFeedback startupFeedback;
    private static boolean baseReplacementPending;
    private TextView patchSummary;
    private TextView patchBanner;
    private final Runnable reflowPatchBanner = this::fitPatchBanner;
    private final View.OnLayoutChangeListener patchBoundsChanged = (v, l, t, r, b, ol, ot, or, ob) -> {
        if (r - l != or - ol || b - t != ob - ot) schedulePatchReflow();
    };
    private boolean startupNoticesPending;
    private boolean checkingStartupCrash;
    private final Runnable hidePatchBanner = this::clearPatchBanner;
    private static volatile String ACTIVE_PATCH_BOOT_TOKEN = null;
    private static volatile String BUNDLED_CODE_PAK_SHA256 = null;
    private static volatile boolean BUNDLED_CODE_PAK_READY = false;
    private static volatile WeakReference<TE4Activity> ACTIVE_ACTIVITY_REF = new WeakReference<>(null);

    /* Immutable [left, top, right, bottom] snapshot in physical pixels,
     * published exclusively from the Android UI thread and read lock-free
     * from the SDL thread via JNI. */
    private volatile int[] cachedCutoutInsets = new int[] { 0, 0, 0, 0 };
    private ExecutorService diagExecutor;
    private AlertDialog crashPromptDialog;
    private DiagnosticLogManager.PendingCrashReport pendingStartupCrash;
    private android.app.Dialog importPromptDialog;
    private boolean saveUiResumed;
    private Page displayedSavePage;
    private ListView saveReadingList;
    private AlertDialog addonImportDialog;
    private AlertDialog patchManagerDialog;
    private AlertDialog patchProgressDialog;
    private TextView patchProgressMessageView;
    private ProgressBar patchProgressBar;
    private static volatile AtomicBoolean assetsImportCancelFlag;
    // A restored SAF result can arrive before onResume and before the save barrier completes.
    private static Uri startupSelection;
    private static boolean startupSelectionIsBase;
    private static PatchImportManager.ImportResult startupBaseResult;
    private static String startupBaseName;
    private AlertDialog patchResultDialog;
    private AlertDialog patchNoticeDialog;
    private AlertDialog exportChooserDialog;
    private AlertDialog startupGateDialog;
    private Object backInvokedCallback;
    private volatile File pendingExportSaveFile;
    private volatile String pendingExportSaveName;
    private volatile String pendingExportSaveKind;
    private final AtomicBoolean exportCopyTaskQueued = new AtomicBoolean(false);
    private volatile Uri pendingExportCopyUri;
    private volatile int[] lastGestureExclusionFlatRects;
    private View.OnLayoutChangeListener gestureExclusionLayoutListener;
    private volatile int requestedDisplayFps = 0;
    private SurfaceHolder.Callback refreshRateSurfaceCallback;
    private SurfaceHolder refreshRateSurfaceHolder;
    private volatile boolean startupGateBlocking = false;
    private StartupGateReason startupGateReason = StartupGateReason.NONE;
    private final DiagnosticLogManager.DiagnosticRequests<AlertDialog> diagnostics =
            new DiagnosticLogManager.DiagnosticRequests<>();
    private final Object baseAssetsMissingLock = new Object();
    private CountDownLatch baseAssetsMissingLatch;
    private final AtomicBoolean savesExportInFlight = new AtomicBoolean(false);
    private volatile long pendingPickerToken = 0L;
    private volatile long pendingAddonPickerToken = 0L;
    private volatile long pendingPatchPickerToken = 0L;
    private volatile long pendingAssetsPickerToken = 0L;

    @SuppressWarnings("deprecation")
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        Context appCtx = getApplicationContext();
        // Ensure persistent user addon directory exists before native PhysFS mount.
        //noinspection ResultOfMethodCallIgnored
        new File(appCtx.getFilesDir(), "game/addons").mkdirs();
        DiagnosticLogManager.installCrashHandler(appCtx);
        DiagnosticLogManager.rotateEngineLogOnStartup(appCtx);
        boolean wantNoJit = DiagnosticLogManager.isNoJitSafeModeEnabled(appCtx.getFilesDir());
        boolean appliedNoJit = false;
        try {
            if (wantNoJit) {
                Os.setenv("TE4_DISABLE_JIT", "1", true);
                appliedNoJit = "1".equals(Os.getenv("TE4_DISABLE_JIT"));
            } else {
                Os.unsetenv("TE4_DISABLE_JIT");
                appliedNoJit = "1".equals(Os.getenv("TE4_DISABLE_JIT"));
            }
        } catch (ErrnoException | RuntimeException e) {
            android.util.Log.w("TE4Activity", "Failed to update TE4_DISABLE_JIT env (want=" + wantNoJit + ")", e);
            try {
                appliedNoJit = "1".equals(Os.getenv("TE4_DISABLE_JIT"));
            } catch (RuntimeException ignored) {
                appliedNoJit = false;
            }
        }
        DiagnosticLogManager.setEffectiveNoJitApplied(appliedNoJit);
        startupGateBlocking = true;
        startupGateReason = StartupGateReason.SAVE_CHECK;
        preparePreGameRecreation();
        super.onCreate(savedInstanceState);
        if (mBrokenLibraries || mSurface == null) return;
        ACTIVE_ACTIVITY_REF = new WeakReference<>(this);
        if (savedInstanceState != null) {
            long savedPicker = savedInstanceState.getLong(STATE_PENDING_PICKER_TOKEN, 0L);
            Page picker = SAVE_FLOW.page();
            if (picker != null && picker.step == Step.PICKING && picker.token == savedPicker) {
                pendingPickerToken = savedPicker;
            }
            pendingAddonPickerToken = savedInstanceState.getLong(STATE_PENDING_ADDON_PICKER_TOKEN, 0L);
            pendingPatchPickerToken = savedInstanceState.getLong(STATE_PENDING_PATCH_PICKER_TOKEN, 0L);
            pendingAssetsPickerToken = savedInstanceState.getLong(STATE_PENDING_ASSETS_PICKER_TOKEN, 0L);
            if (pendingPatchPickerToken != 0L) {
                PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(0L, pendingPatchPickerToken);
            }
            if (pendingAssetsPickerToken != 0L) {
                PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(0L, pendingAssetsPickerToken);
            }
            String restoredExportPath = savedInstanceState.getString(STATE_PENDING_EXPORT_FILE, null);
            int request = savedInstanceState.getInt(STATE_EXPORT_REQUEST,
                    restoredExportPath == null ? 0 : REQ_SAVE_EXPORT_DOCUMENT);
            // Consume the result even if retention removed the source while SAF owned the window.
            if (documents.restore(request)) {
                EXPORT_UI_ACTIVE.set(true);
                pendingCrashReceipt = savedInstanceState.getByteArray(STATE_CRASH_RECEIPT);
                pendingExportSaveKind = savedInstanceState.getString(STATE_PENDING_EXPORT_KIND, null);
            }
            if (documents.pending() != 0 && restoredExportPath != null && !restoredExportPath.isEmpty()) {
                File candidate = new File(restoredExportPath);
                if (isAllowedExportSourceFile(appCtx, candidate)) {
                    pendingExportSaveFile = candidate;
                    pendingExportSaveName = savedInstanceState.getString(STATE_PENDING_EXPORT_NAME, candidate.getName());
                }
            }
        }
        diagExecutor = Executors.newSingleThreadExecutor();
        // Install display cutout listener and Android 13+/14+ Predictive Back handler BEFORE
        // any early startup-gate return so resuming startup never loses insets or back routing.
        installDisplayCutoutListener();
        installRefreshRateSurfaceCallback();
        registerPredictiveBackCallback();
        applyImmersiveFullscreen();

        SAVE_STARTUP.start(appCtx.getFilesDir());
    }

    // SDLSurface.surfaceChanged is the transition that allows SDLThread to run. Hide the
    // surface before SDLActivity attaches it to the window, including multi-window resume.
    @Override
    protected org.libsdl.app.SDLSurface createSDLSurface(Context context) {
        org.libsdl.app.SDLSurface surface = super.createSDLSurface(context);
        surface.setVisibility(View.GONE);
        return surface;
    }

    private static void preparePreGameRecreation() {
        // SDL 3.4 increments its native activity counter even before SDL_main. On an actual
        // pre-game recreation only, opt in via SDL's persistent hint. Preserve the original
        // exit-on-recreation policy once the surface has ever been released to the engine.
        if (preGameRecreation && surfaceReleased) {
            System.exit(0);
            return;
        }
        if (!mActivityCreated || mBrokenLibraries || surfaceReleased || mSDLThread != null
                || mSDLMainFinished || SDLActivity.nativeAllowRecreateActivity()) return;
        String hint = "SDL_ANDROID_ALLOW_RECREATE_ACTIVITY";
        String old = Os.getenv(hint);
        SDLActivity.nativeSetenv(hint, "1");
        preGameRecreation = true;
        try {
            if (old == null) Os.unsetenv(hint);
            else Os.setenv(hint, old, true);
        } catch (ErrnoException e) {
            android.util.Log.w("TE4Activity", "Could not restore SDL recreation environment", e);
        }
    }

    private static void postStartupState() {
        MAIN.post(() -> {
            TE4Activity target = ACTIVE_ACTIVITY_REF.get();
            if (target != null) target.renderStartup();
        });
    }

    private boolean currentStartup() {
        return ACTIVE_ACTIVITY_REF.get() == this && mSingleton == this && saveUiResumed
                && !isFinishing() && !isDestroyed() && startupGateBlocking;
    }

    private void renderStartup() {
        if (!currentStartup()) return;
        if ((startupGateReason == StartupGateReason.RECOVERY_FAILED
                || startupGateReason == StartupGateReason.SAVE_RESULT)
                && (startupGateDialog == null || !startupGateDialog.isShowing())) {
            startupGateReason = StartupGateReason.SAVE_CHECK;
        }
        if (startupGateReason == StartupGateReason.MISSING_BASE_ASSETS && !surfaceReleased) {
            resumeBaseSelection();
            return;
        }
        if (startupGateReason == StartupGateReason.CODE_PAK_FAILED
                && startupActivationState == StartupActivationState.CODE_FAILED
                && (startupGateDialog == null || !startupGateDialog.isShowing())) {
            showBlockingCodePakFailedDialog();
            return;
        }
        if (startupGateReason == StartupGateReason.PATCH_ACTIVATION) {
            runAsyncStartupPatchActivation();
            return;
        }
        if (startupGateReason != StartupGateReason.SAVE_CHECK) return;
        SaveStartup.State state = SAVE_STARTUP.state();
        if (state == null) return;
        if (state.running()) {
            if (startupProgress == null && !progressScheduled) {
                progressScheduled = true;
                MAIN.postDelayed(showStartupProgress, 120);
            } else if (startupProgress != null) {
                startupProgress.setText(state.message());
            }
            return;
        }
        clearStartupProgress();
        if (state.failed()) {
            startupGateReason = StartupGateReason.RECOVERY_FAILED;
            showBlockingRecoveryFailedDialog(state);
        } else if (state.notice) {
            startupGateReason = StartupGateReason.SAVE_RESULT;
            showSaveResult(state);
        } else if (state.rollbackGate) {
            startupGateReason = StartupGateReason.ROLLBACK_GATE;
            Page page = SAVE_FLOW.page();
            if (page == null || !page.gate) showBlockingUnconfirmedImportDialog(null);
            else renderSavePage();
        } else if (state.permitsAssets()) {
            startupGateReason = StartupGateReason.PATCH_ACTIVATION;
            runAsyncStartupPatchActivation();
        }
    }

    private final Runnable showStartupProgress = () -> {
        progressScheduled = false;
        SaveStartup.State state = SAVE_STARTUP.state();
        if (!currentStartup() || state == null || startupProgress != null) return;
        boolean assets = startupGateReason == StartupGateReason.PATCH_ACTIVATION
                && startupActivationState == StartupActivationState.IN_PROGRESS;
        if (!assets && (startupGateReason != StartupGateReason.SAVE_CHECK || !state.running())) return;
        startupProgress = new TextView(this);
        startupProgress.setGravity(android.view.Gravity.CENTER);
        startupProgress.setTextColor(0xffffffff);
        startupProgress.setBackgroundColor(0xff111920);
        startupProgress.setTextSize(20);
        startupProgress.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        startupProgress.setText(assets ? "正在检查游戏资源…" : state.message());
        mLayout.addView(startupProgress, -1, -1);
    };

    private void clearStartupProgress() {
        MAIN.removeCallbacks(showStartupProgress);
        progressScheduled = false;
        if (startupProgress != null && startupProgress.getParent() instanceof android.view.ViewGroup) {
            ((android.view.ViewGroup) startupProgress.getParent()).removeView(startupProgress);
        }
        startupProgress = null;
    }

    @Override
    public void onBackPressed() {
        if (!startupGateBlocking) super.onBackPressed();
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        // Startup dialogs own their own windows. Keep keys away from SDL while its surface is hidden.
        if (startupGateBlocking && !mBrokenLibraries) {
            int code = event.getKeyCode();
            return code != KeyEvent.KEYCODE_VOLUME_UP && code != KeyEvent.KEYCODE_VOLUME_DOWN
                    && code != KeyEvent.KEYCODE_VOLUME_MUTE;
        }
        return super.dispatchKeyEvent(event);
    }

    private void installDisplayCutoutListener() {
        Window win = getWindow();
        if (win != null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && Build.VERSION.SDK_INT < 35) {
                WindowManager.LayoutParams lp = win.getAttributes();
                lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
                win.setAttributes(lp);
            }
            /* SDLSurface registers its own OnApplyWindowInsetsListener on the
             * child SurfaceView, not on decorView; always forward to
             * v.onApplyWindowInsets(insets) so SDL_GetWindowSafeArea() is
             * unaffected. */
            View decor = win.getDecorView();
            if (decor != null) {
                decor.setOnApplyWindowInsetsListener((v, insets) -> {
                    updateCutoutInsets(insets);
                    return v.onApplyWindowInsets(insets);
                });
                decor.post(this::updateCutoutInsetsFromWindow);
            }
            View layoutTarget = (mSurface != null) ? mSurface : decor;
            if (layoutTarget != null && gestureExclusionLayoutListener == null) {
                gestureExclusionLayoutListener = (v, l, t, r, b, ol, ot, or, ob) -> {
                    if ((r - l) > 0 && (b - t) > 0 && lastGestureExclusionFlatRects != null) {
                        applyCachedGestureExclusionRectsOnUi();
                    }
                };
                layoutTarget.addOnLayoutChangeListener(gestureExclusionLayoutListener);
            }
        }
        updateCutoutInsetsFromWindow();
    }

    private void registerPredictiveBackCallback() {
        if (Build.VERSION.SDK_INT < 33 || backInvokedCallback != null) {
            return;
        }
        try {
            OnBackInvokedCallback cb = () -> {
                if (startupGateBlocking) {
                    return;
                }
                SDLActivity.onNativeKeyDown(KeyEvent.KEYCODE_BACK);
                SDLActivity.onNativeKeyUp(KeyEvent.KEYCODE_BACK);
            };
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    OnBackInvokedDispatcher.PRIORITY_DEFAULT, cb);
            backInvokedCallback = cb;
        } catch (RuntimeException ignored) {
        }
    }

    @SuppressWarnings("deprecation")
    private void applyImmersiveFullscreen() {
        Window win = getWindow();
        if (win == null) {
            return;
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                WindowInsetsController controller = win.getInsetsController();
                if (controller != null) {
                    controller.hide(WindowInsets.Type.statusBars() | WindowInsets.Type.navigationBars());
                    controller.setSystemBarsBehavior(
                            WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                }
            } catch (RuntimeException ignored) {
            }
        } else {
            View decor = win.peekDecorView();
            if (decor != null) {
                decor.setSystemUiVisibility(
                        View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                        | View.SYSTEM_UI_FLAG_FULLSCREEN
                        | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                        | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                        | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                        | View.SYSTEM_UI_FLAG_LAYOUT_STABLE);
            }
        }
    }

    @Override
    public void onAttachedToWindow() {
        super.onAttachedToWindow();
        updateCutoutInsetsFromWindow();
        applyImmersiveFullscreen();
        reapplyPreferredRefreshRateIfSet();
    }

    @Override
    protected void onResume() {
        super.onResume();
        saveUiResumed = true;
        if (!startupGateBlocking || startupGateReason == StartupGateReason.ROLLBACK_GATE) renderSavePage();
        else renderStartup();
        renderPatchBanner();
        updateCutoutInsetsFromWindow();
        applyImmersiveFullscreen();
        reapplyPreferredRefreshRateIfSet();
    }

    @Override
    protected void onPause() {
        saveUiResumed = false;
        clearPatchBanner();
        clearStartupProgress();
        dismissSavePage();
        super.onPause();
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) {
            presentStartupCrashIfIdle();
            renderPatchBanner();
        } else clearPatchBanner();
        updateCutoutInsetsFromWindow();
        if (hasFocus) {
            applyImmersiveFullscreen();
            applyCachedGestureExclusionRectsOnUi();
        }
    }

    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        Page reading = displayedSavePage;
        rememberSavePosition();
        super.onConfigurationChanged(newConfig);
        if (startupProgress != null) startupProgress.setTextSize(20);
        if (patchBanner != null) schedulePatchReflow();
        if (ownsSavePage(reading) && reading.hasDialog()) {
            renderSavePage(reading, true);
        }
        updateCutoutInsetsFromWindow();
        Window win = getWindow();
        View decor = win != null ? win.peekDecorView() : null;
        if (decor != null) {
            decor.post(() -> {
                updateCutoutInsetsFromWindow();
                applyImmersiveFullscreen();
                applyCachedGestureExclusionRectsOnUi();
                reapplyPreferredRefreshRateIfSet();
            });
        }
    }

    static final class DisplayModeSpec {
        final int modeId;
        final int physicalWidth;
        final int physicalHeight;
        final float refreshRate;

        DisplayModeSpec(int modeId, int physicalWidth, int physicalHeight, float refreshRate) {
            this.modeId = modeId;
            this.physicalWidth = physicalWidth;
            this.physicalHeight = physicalHeight;
            this.refreshRate = refreshRate;
        }
    }

    /**
     * Pure display refresh-rate selection and clamping policy, kept in a static
     * nested class so host-side JVM tests can exercise production selection logic
     * without initializing Android Activity state.
     */
    static final class DisplayRefreshPolicy {
        static final int MIN_TARGET_FPS = 1;
        static final int MAX_TARGET_FPS = 240;
        static final int MIN_REPORTED_MAX_HZ = 60;
        static final int MAX_REPORTED_MAX_HZ = 240;

        private DisplayRefreshPolicy() {}

        static int clampTargetFps(int targetFps) {
            if (targetFps < MIN_TARGET_FPS) {
                return MIN_TARGET_FPS;
            }
            if (targetFps > MAX_TARGET_FPS) {
                return MAX_TARGET_FPS;
            }
            return targetFps;
        }

        static int clampMaxRefreshRate(float maxHz) {
            if (!Float.isFinite(maxHz) || maxHz <= 0f) {
                return MIN_REPORTED_MAX_HZ;
            }
            int rounded = Math.round(maxHz);
            if (rounded < MIN_REPORTED_MAX_HZ) {
                return MIN_REPORTED_MAX_HZ;
            }
            if (rounded > MAX_REPORTED_MAX_HZ) {
                return MAX_REPORTED_MAX_HZ;
            }
            return rounded;
        }

        static int computeMaxRefreshRate(
                DisplayModeSpec[] modes,
                int currentWidth,
                int currentHeight,
                float fallbackRefreshRate) {
            float bestHz = 0f;
            if (modes != null && currentWidth > 0 && currentHeight > 0) {
                for (DisplayModeSpec m : modes) {
                    if (m == null || !Float.isFinite(m.refreshRate) || m.refreshRate <= 0f) {
                        continue;
                    }
                    if (m.physicalWidth != currentWidth || m.physicalHeight != currentHeight) {
                        continue;
                    }
                    if (m.refreshRate > bestHz) {
                        bestHz = m.refreshRate;
                    }
                }
            }
            if (bestHz <= 0f && Float.isFinite(fallbackRefreshRate) && fallbackRefreshRate > 0f) {
                bestHz = fallbackRefreshRate;
            }
            return clampMaxRefreshRate(bestHz);
        }

        /**
         * Selects the best same-resolution DisplayModeSpec for {@code targetFps}:
         * prefers the lowest refresh rate >= (targetFps - 0.5f), otherwise falls
         * back to the highest same-resolution refresh rate. Never crosses physical
         * resolutions; returns null when current dimensions are unknown or no
         * matching mode exists.
         */
        static DisplayModeSpec selectPreferredDisplayMode(
                DisplayModeSpec[] modes,
                int currentWidth,
                int currentHeight,
                int targetFps) {
            if (modes == null || modes.length == 0 || currentWidth <= 0 || currentHeight <= 0) {
                return null;
            }
            int clampedTarget = clampTargetFps(targetFps);
            float threshold = clampedTarget - 0.5f;
            DisplayModeSpec bestAtOrAbove = null;
            DisplayModeSpec bestHighest = null;
            for (DisplayModeSpec m : modes) {
                if (m == null || !Float.isFinite(m.refreshRate) || m.refreshRate <= 0f) {
                    continue;
                }
                if (m.physicalWidth != currentWidth || m.physicalHeight != currentHeight) {
                    continue;
                }
                if (m.refreshRate >= threshold) {
                    if (bestAtOrAbove == null || m.refreshRate < bestAtOrAbove.refreshRate - 0.01f) {
                        bestAtOrAbove = m;
                    }
                }
                if (bestHighest == null || m.refreshRate > bestHighest.refreshRate + 0.01f) {
                    bestHighest = m;
                }
            }
            return (bestAtOrAbove != null) ? bestAtOrAbove : bestHighest;
        }

        static int resolvePreferredDisplayModeId(DisplayModeSpec chosen) {
            return (chosen != null) ? chosen.modeId : 0;
        }
    }

    private void installRefreshRateSurfaceCallback() {
        try {
            if (mSurface != null && refreshRateSurfaceCallback == null) {
                SurfaceHolder holder = mSurface.getHolder();
                if (holder != null) {
                    SurfaceHolder.Callback cb = new SurfaceHolder.Callback() {
                        @Override
                        public void surfaceCreated(SurfaceHolder h) {
                            reapplyPreferredRefreshRateIfSet();
                        }

                        @Override
                        public void surfaceChanged(SurfaceHolder h, int format, int width, int height) {
                            reapplyPreferredRefreshRateIfSet();
                        }

                        @Override
                        public void surfaceDestroyed(SurfaceHolder h) {
                        }
                    };
                    holder.addCallback(cb);
                    refreshRateSurfaceCallback = cb;
                    refreshRateSurfaceHolder = holder;
                }
            }
        } catch (Throwable ignored) {
        }
    }

    private void reapplyPreferredRefreshRateIfSet() {
        int fps = requestedDisplayFps;
        if (fps > 0) {
            applyPreferredRefreshRateOnUi(fps);
        }
    }

    @SuppressWarnings("deprecation")
    private Display getCurrentDisplayCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Display d = getDisplay();
                if (d != null) {
                    return d;
                }
            }
            WindowManager wm = getWindowManager();
            if (wm != null) {
                return wm.getDefaultDisplay();
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    private DisplayModeSpec[] queryDisplayModes(
            Display display,
            int[] outCurrentDims,
            float[] outFallbackRate) {
        outCurrentDims[0] = 0;
        outCurrentDims[1] = 0;
        outFallbackRate[0] = 60f;
        if (display == null) {
            return null;
        }
        try {
            float curRate = display.getRefreshRate();
            if (Float.isFinite(curRate) && curRate > 0f) {
                outFallbackRate[0] = curRate;
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                Display.Mode currentMode = display.getMode();
                if (currentMode != null) {
                    outCurrentDims[0] = currentMode.getPhysicalWidth();
                    outCurrentDims[1] = currentMode.getPhysicalHeight();
                    float modeRate = currentMode.getRefreshRate();
                    if (Float.isFinite(modeRate) && modeRate > 0f) {
                        outFallbackRate[0] = modeRate;
                    }
                }
                Display.Mode[] supported = display.getSupportedModes();
                if (supported != null && supported.length > 0) {
                    DisplayModeSpec[] specs = new DisplayModeSpec[supported.length];
                    for (int i = 0; i < supported.length; i++) {
                        Display.Mode m = supported[i];
                        if (m != null) {
                            specs[i] = new DisplayModeSpec(
                                    m.getModeId(),
                                    m.getPhysicalWidth(),
                                    m.getPhysicalHeight(),
                                    m.getRefreshRate());
                        }
                    }
                    return specs;
                }
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    private Surface findActiveSdlSurface() {
        try {
            SurfaceView sv = mSurface;
            if (sv != null) {
                SurfaceHolder holder = sv.getHolder();
                if (holder != null) {
                    Surface s = holder.getSurface();
                    if (s != null && s.isValid()) {
                        return s;
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        try {
            Surface s = SDLActivity.getNativeSurface();
            if (s != null && s.isValid()) {
                return s;
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    /**
     * Returns the maximum integer refresh rate supported at the current display's
     * physical resolution (clamped to [60, 240], minimum 60). Safe to call from
     * the SDL thread via JNI.
     */
    public int getMaxDisplayRefreshRate() {
        try {
            Display display = getCurrentDisplayCompat();
            int[] curDims = new int[2];
            float[] fallbackRate = new float[1];
            DisplayModeSpec[] specs = queryDisplayModes(display, curDims, fallbackRate);
            return DisplayRefreshPolicy.computeMaxRefreshRate(
                    specs, curDims[0], curDims[1], fallbackRate[0]);
        } catch (Throwable ignored) {
            return DisplayRefreshPolicy.MIN_REPORTED_MAX_HZ;
        }
    }

    /**
     * Records the user's requested target FPS (clamped to [1, 240]) and applies
     * Window preferredDisplayModeId / preferredRefreshRate and API 30+ Surface
     * frame-rate hints on the UI thread. Must only be invoked for real target FPS
     * changes, never for temporary adaptive foreground throttling.
     */
    public void setPreferredRefreshRate(int targetFps) {
        final int clamped = DisplayRefreshPolicy.clampTargetFps(targetFps);
        requestedDisplayFps = clamped;
        if (isFinishing() || isDestroyed()) {
            return;
        }
        try {
            runOnUiThread(() -> applyPreferredRefreshRateOnUi(clamped));
        } catch (Throwable ignored) {
        }
    }

    private void applyPreferredRefreshRateOnUi(int targetFps) {
        if (targetFps <= 0 || isFinishing() || isDestroyed()) {
            return;
        }
        final int clamped = DisplayRefreshPolicy.clampTargetFps(targetFps);
        Window win;
        try {
            win = getWindow();
        } catch (Throwable ignored) {
            return;
        }
        if (win == null) {
            return;
        }
        Display display = getCurrentDisplayCompat();
        int[] curDims = new int[2];
        float[] fallbackRate = new float[1];
        DisplayModeSpec[] specs = queryDisplayModes(display, curDims, fallbackRate);
        DisplayModeSpec chosen = DisplayRefreshPolicy.selectPreferredDisplayMode(
                specs, curDims[0], curDims[1], clamped);
        float chosenRate = (chosen != null) ? chosen.refreshRate : (float) clamped;

        try {
            WindowManager.LayoutParams lp = win.getAttributes();
            if (lp != null) {
                boolean changed = false;
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    int desiredModeId = DisplayRefreshPolicy.resolvePreferredDisplayModeId(chosen);
                    if (lp.preferredDisplayModeId != desiredModeId) {
                        lp.preferredDisplayModeId = desiredModeId;
                        changed = true;
                    }
                }
                if (Math.abs(lp.preferredRefreshRate - chosenRate) > 0.01f) {
                    lp.preferredRefreshRate = chosenRate;
                    changed = true;
                }
                if (changed) {
                    win.setAttributes(lp);
                }
            }
        } catch (Throwable ignored) {
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                Surface surface = findActiveSdlSurface();
                if (surface != null && surface.isValid()) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        surface.setFrameRate(
                                chosenRate,
                                Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                                Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS);
                    } else {
                        surface.setFrameRate(
                                chosenRate,
                                Surface.FRAME_RATE_COMPATIBILITY_DEFAULT);
                    }
                }
            } catch (Throwable ignored) {
            }
        }
    }

    private void updateCutoutInsetsFromWindow() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            return;
        }
        Window win = getWindow();
        if (win == null) {
            return;
        }
        View decor = win.peekDecorView();
        if (decor == null) {
            return;
        }
        updateCutoutInsets(decor.getRootWindowInsets());
    }

    private void updateCutoutInsets(WindowInsets insets) {
        if (insets == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            return;
        }
        int l = 0, t = 0, r = 0, b = 0;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Insets cutout = insets.getInsets(WindowInsets.Type.displayCutout());
            if (cutout != null) {
                l = Math.max(0, cutout.left);
                t = Math.max(0, cutout.top);
                r = Math.max(0, cutout.right);
                b = Math.max(0, cutout.bottom);
            }
        } else {
            DisplayCutout cutout = insets.getDisplayCutout();
            if (cutout != null) {
                l = Math.max(0, cutout.getSafeInsetLeft());
                t = Math.max(0, cutout.getSafeInsetTop());
                r = Math.max(0, cutout.getSafeInsetRight());
                b = Math.max(0, cutout.getSafeInsetBottom());
            }
        }
        int[] old = cachedCutoutInsets;
        cachedCutoutInsets = new int[] { l, t, r, b };
        if (patchBanner != null && (old[0] != l || old[1] != t || old[2] != r || old[3] != b)) {
            schedulePatchReflow();
        }
    }

    /**
     * Returns raw display-cutout insets [left, top, right, bottom] in physical
     * pixels without folding in systemBars/systemGestures, or all zeros when
     * unavailable. Reads only the volatile snapshot published on the UI thread;
     * never touches Window/View/WindowInsets or blocks.
     */
    public int[] getDisplayCutoutInsets() {
        int[] s = cachedCutoutInsets;
        return new int[] { s[0], s[1], s[2], s[3] };
    }

    /**
     * Updates Android API 29+ system gesture exclusion rectangles for active left/right
     * edge HUD controls, strictly clamping each vertical edge to Android's 200dp budget.
     * Safe to invoke from the SDL thread via JNI; work is posted to the UI thread.
     */
    public boolean setSystemGestureExclusionRects(final int[] flatRects) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return false;
        }
        if (isFinishing() || isDestroyed()) {
            return false;
        }
        lastGestureExclusionFlatRects = (flatRects != null) ? flatRects.clone() : new int[0];
        try {
            runOnUiThread(this::applyCachedGestureExclusionRectsOnUi);
            return true;
        } catch (RuntimeException ignored) {
            return false;
        }
    }

    private void applyCachedGestureExclusionRectsOnUi() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || isFinishing() || isDestroyed()) {
            return;
        }
        int[] cached = lastGestureExclusionFlatRects;
        if (cached == null) {
            return;
        }
        Window win = getWindow();
        View target = (mSurface != null) ? mSurface : (win != null ? win.peekDecorView() : null);
        if (target == null) {
            return;
        }
        int vw = target.getWidth();
        int vh = target.getHeight();
        if (vw <= 0 || vh <= 0) {
            return;
        }
        float density = getResources().getDisplayMetrics().density;
        int maxEdgePx = Math.max(1, Math.round(200f * density));
        int edgeStripPx = Math.max(24, Math.round(48f * density));
        int[] clamped = DiagnosticLogManager.clampGestureExclusionRects(
                cached, vw, vh, maxEdgePx, edgeStripPx);
        List<Rect> rects = new ArrayList<>(clamped.length / 4);
        for (int i = 0; i + 3 < clamped.length; i += 4) {
            rects.add(new Rect(clamped[i], clamped[i + 1], clamped[i + 2], clamped[i + 3]));
        }
        try {
            target.setSystemGestureExclusionRects(rects);
        } catch (RuntimeException ignored) {
        }
    }

    public boolean getAndroidNoJitSafeMode() {
        Context appCtx = getApplicationContext();
        return appCtx != null && DiagnosticLogManager.isNoJitSafeModeEnabled(appCtx.getFilesDir());
    }

    public boolean setAndroidNoJitSafeMode(boolean enabled) {
        Context appCtx = getApplicationContext();
        return appCtx != null && DiagnosticLogManager.setNoJitSafeModeEnabled(appCtx.getFilesDir(), enabled);
    }

    /**
     * Triggers a short one-shot haptic vibration without touching any View or
     * Window, so it is safe to call from the SDL thread via JNI.
     * kind: 0 = light (12 ms), 1 = confirm (22 ms), 2 = long-press (30 ms).
     *
     * @return true if vibrate() was actually invoked without throwing, false otherwise.
     */
    @SuppressWarnings("deprecation")
    public boolean performHaptic(int kind) {
        long durationMs;
        if (kind == 0) {
            durationMs = 12L;
        } else if (kind == 1) {
            durationMs = 22L;
        } else if (kind == 2) {
            durationMs = 30L;
        } else {
            return false;
        }
        try {
            Context ctx = getApplicationContext();
            if (ctx == null) {
                return false;
            }
            Vibrator vibrator = null;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                VibratorManager vm = (VibratorManager) ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE);
                if (vm != null) {
                    vibrator = vm.getDefaultVibrator();
                }
            } else {
                vibrator = (Vibrator) ctx.getSystemService(Context.VIBRATOR_SERVICE);
            }
            if (vibrator == null || !vibrator.hasVibrator()) {
                return false;
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createOneShot(durationMs, VibrationEffect.DEFAULT_AMPLITUDE));
            } else {
                vibrator.vibrate(durationMs);
            }
            return true;
        } catch (RuntimeException ignored) {
            // Includes SecurityException; never crash on missing permission, restricted vibrator, or headless device.
            return false;
        }
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        if (outState != null) {
            if (pendingPickerToken != 0L) {
                outState.putLong(STATE_PENDING_PICKER_TOKEN, pendingPickerToken);
            }
            if (pendingAddonPickerToken != 0L) {
                outState.putLong(STATE_PENDING_ADDON_PICKER_TOKEN, pendingAddonPickerToken);
            }
            if (pendingPatchPickerToken != 0L) {
                outState.putLong(STATE_PENDING_PATCH_PICKER_TOKEN, pendingPatchPickerToken);
            }
            if (pendingAssetsPickerToken != 0L) {
                outState.putLong(STATE_PENDING_ASSETS_PICKER_TOKEN, pendingAssetsPickerToken);
            }
            outState.putInt(STATE_EXPORT_REQUEST, documents.pending());
            outState.putByteArray(STATE_CRASH_RECEIPT, pendingCrashReceipt);
            outState.putString(STATE_PENDING_EXPORT_KIND, pendingExportSaveKind);
            File expFile = pendingExportSaveFile;
            if (expFile != null) {
                try {
                    outState.putString(STATE_PENDING_EXPORT_FILE, expFile.getCanonicalPath());
                    if (pendingExportSaveName != null) {
                        outState.putString(STATE_PENDING_EXPORT_NAME, pendingExportSaveName);
                    }
                } catch (IOException ignored) {
                }
            }
        }
    }

    @Override
    public void onTrimMemory(int level) {
        // Only forward genuine memory-pressure levels to SDLActivity (which invokes nativeLowMemory()).
        // Routine background transitions (TRIM_MEMORY_UI_HIDDEN=20, TRIM_MEMORY_RUNNING_MODERATE=5,
        // TRIM_MEMORY_BACKGROUND=40) must not trigger low-memory map FBO degradation (M2).
        if (level == TRIM_MEMORY_RUNNING_LOW
                || level == TRIM_MEMORY_RUNNING_CRITICAL
                || level >= TRIM_MEMORY_MODERATE) {
            super.onTrimMemory(level);
        }
    }

    @Override
    protected void onDestroy() {
        clearPatchBanner();
        clearStartupProgress();
        if (Build.VERSION.SDK_INT >= 33 && backInvokedCallback != null) {
            try {
                getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback(
                        (OnBackInvokedCallback) backInvokedCallback);
            } catch (RuntimeException ignored) {
            }
            backInvokedCallback = null;
        }
        dismissAndReleaseFatalGraphicsWait();
        releaseBaseAssetsMissingWait();
        savesExportInFlight.set(false);
        // Only release token if the Activity is genuinely finishing (not rotating/recreating for SAF result) (M46).
        if (isFinishing()) {
            AtomicBoolean cancel = ACTIVE_ACTIVITY_REF.get() == this ? assetsImportCancelFlag : null;
            if (cancel != null) {
                cancel.set(true);
            }
            long pickerTok = pendingPickerToken;
            if (pickerTok != 0L && ACTIVE_ACTIVITY_REF.get() == this) {
                pendingPickerToken = 0L;
                SAVE_FLOW.pickerResult(pickerTok, false);
            }
            long addonTok = pendingAddonPickerToken;
            if (addonTok != 0L) {
                pendingAddonPickerToken = 0L;
                ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(addonTok, 0L);
            }
            long patchTok = pendingPatchPickerToken;
            if (patchTok != 0L) {
                pendingPatchPickerToken = 0L;
                PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(patchTok, 0L);
            }
            long assetsTok = pendingAssetsPickerToken;
            if (assetsTok != 0L) {
                pendingAssetsPickerToken = 0L;
                PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(assetsTok, 0L);
            }
            pendingExportSaveFile = null;
            pendingExportSaveName = null;
            pendingExportSaveKind = null;
            pendingCrashReceipt = null;
            if (ACTIVE_ACTIVITY_REF.get() == this) EXPORT_UI_ACTIVE.set(false);
        }
        if (gestureExclusionLayoutListener != null) {
            Window win = getWindow();
            View layoutTarget = (mSurface != null) ? mSurface : (win != null ? win.peekDecorView() : null);
            if (layoutTarget != null) {
                layoutTarget.removeOnLayoutChangeListener(gestureExclusionLayoutListener);
            }
            gestureExclusionLayoutListener = null;
        }
        if (refreshRateSurfaceCallback != null) {
            SurfaceHolder.Callback cb = refreshRateSurfaceCallback;
            SurfaceHolder holder = refreshRateSurfaceHolder;
            refreshRateSurfaceCallback = null;
            refreshRateSurfaceHolder = null;
            try {
                if (holder == null && mSurface != null) {
                    holder = mSurface.getHolder();
                }
                if (holder != null) {
                    holder.removeCallback(cb);
                }
            } catch (Throwable ignored) {
            }
        }
        if (ACTIVE_ACTIVITY_REF.get() == this) {
            ACTIVE_ACTIVITY_REF = new WeakReference<>(null);
        }
        if (startupGateDialog != null) {
            try {
                startupGateDialog.dismiss();
            } catch (Throwable ignored) {
            }
            startupGateDialog = null;
        }
        if (crashPromptDialog != null) {
            try {
                crashPromptDialog.dismiss();
            } catch (Throwable ignored) {
            }
            crashPromptDialog = null;
        }
        dismissSavePage();
        if (addonImportDialog != null) {
            try {
                addonImportDialog.dismiss();
            } catch (Throwable ignored) {
            }
            addonImportDialog = null;
        }
        if (patchManagerDialog != null) {
            try {
                patchManagerDialog.dismiss();
            } catch (Throwable ignored) {
            }
            patchManagerDialog = null;
        }
        if (patchProgressDialog != null) {
            try {
                patchProgressDialog.dismiss();
            } catch (Throwable ignored) {
            }
            patchProgressDialog = null;
        }
        if (patchResultDialog != null) {
            try {
                patchResultDialog.dismiss();
            } catch (Throwable ignored) {
            }
            patchResultDialog = null;
        }
        if (patchNoticeDialog != null) {
            try {
                patchNoticeDialog.dismiss();
            } catch (Throwable ignored) {
            }
            patchNoticeDialog = null;
        }
        if (exportChooserDialog != null) {
            if (pendingExportSaveFile == null && (ACTIVE_ACTIVITY_REF.get() == null
                    || ACTIVE_ACTIVITY_REF.get() == this)) EXPORT_UI_ACTIVE.set(false);
            try {
                exportChooserDialog.dismiss();
            } catch (Throwable ignored) {
            }
            exportChooserDialog = null;
        }
        if (diagExecutor != null) {
            List<Runnable> dropped = diagExecutor.shutdownNow();
            diagExecutor = null;
            if (dropped != null && !dropped.isEmpty() && exportCopyTaskQueued.compareAndSet(true, false)) {
                Uri droppedUri = pendingExportCopyUri;
                pendingExportCopyUri = null;
                deleteOrphanExportDocumentQuietly(getApplicationContext(), droppedUri);
                EXPORT_UI_ACTIVE.set(false);
            }
        }
        super.onDestroy();
    }

    private void schedulePendingCrashCheck() {
        ExecutorService exec = diagExecutor;
        if (exec == null || exec.isShutdown()) {
            return;
        }
        final Context appCtx = getApplicationContext();
        checkingStartupCrash = true;
        exec.execute(() -> {
            try {
                final DiagnosticLogManager.PendingCrashReport pending = DiagnosticLogManager.checkPendingCrashReport(appCtx);
                if (pending != null && pending.recent != null) {
                    MAIN.post(() -> {
                        if (ACTIVE_ACTIVITY_REF.get() != this || isFinishing() || isDestroyed()) return;
                        pendingStartupCrash = pending;
                        presentStartupCrashIfIdle();
                    });
                }
            } finally {
                MAIN.post(() -> {
                    checkingStartupCrash = false;
                    renderPatchBanner();
                });
            }
        });
    }

    private void presentStartupCrashIfIdle() {
        if (!diagnostics.normal() || pendingStartupCrash == null || !saveUiResumed || startupGateBlocking || SAVE_FLOW.page() != null
                || ACTIVE_ACTIVITY_REF.get() != this || isFinishing() || isDestroyed()) return;
        // A restored document result can still own the progress or result window.
        for (AlertDialog dialog : new AlertDialog[]{patchProgressDialog, patchResultDialog, patchManagerDialog}) {
            if (dialog != null && dialog.isShowing()) {
                dialog.setOnDismissListener(d -> presentStartupCrashIfIdle());
                return;
            }
        }
        if (!diagnosticUiReady() || (exportChooserDialog != null && exportChooserDialog.isShowing())
                || (crashPromptDialog != null && crashPromptDialog.isShowing())) return;
        DiagnosticLogManager.PendingCrashReport pending = pendingStartupCrash;
        pendingStartupCrash = null;
        showCrashReportDialog(pending.recent, pending);
    }

    private boolean diagnosticUiReady() {
        return diagnostics.normal() && ACTIVE_ACTIVITY_REF.get() == this && saveUiResumed && !isFinishing() && !isDestroyed()
                && !startupGateBlocking && SAVE_FLOW.page() == null && !startupNoticesPending
                && (patchNoticeDialog == null || !patchNoticeDialog.isShowing())
                && (patchManagerDialog == null || !patchManagerDialog.isShowing())
                && (patchProgressDialog == null || !patchProgressDialog.isShowing())
                && (patchResultDialog == null || !patchResultDialog.isShowing());
    }

    private void diagnosticButton(LinearLayout container, String title, View.OnClickListener action) {
        Button button = new Button(this);
        button.setText(title);
        button.setOnClickListener(v -> {
            if (v.isAttachedToWindow() && diagnosticUiReady()) action.onClick(v);
        });
        container.addView(button);
    }

    private void showCrashReportDialog(RecentCrash recent, DiagnosticLogManager.PendingCrashReport pending) {
        boolean startup = pending != null;
        if (!diagnosticUiReady() || (crashPromptDialog != null && crashPromptDialog.isShowing())) return;
        clearPatchBanner();
        int pad = (int) (16 * getResources().getDisplayMetrics().density);
        ScrollView scroll = new ScrollView(this);
        LinearLayout container = new LinearLayout(this);
        container.setOrientation(LinearLayout.VERTICAL);
        container.setPadding(pad, pad / 2, pad, pad / 2);
        scroll.addView(container);
        AlertDialog dialog = new AlertDialog.Builder(this)
                .setTitle(startup ? "检测到游戏异常退出" : "最近一次异常")
                .setView(scroll)
                .setNegativeButton(startup ? "继续游戏" : "关闭", null)
                .create();
        TextView summary = new TextView(this);
        summary.setTextSize(17);
        String message = recent == null ? "暂时无法读取异常记录，仍可导出最新日志。" : recent.summary()
                + (startup && !pending.persisted ? "\n未能保存异常记录，请现在复制摘要。"
                        : "\n关闭后可从「选项 → 导出 / 分享日志」再次查看。")
                + "\n日志可能包含设备和游戏信息，分享前请先查看。";
        summary.setText(message);
        container.addView(summary);
        if (recent != null) {
            TextView detail = new TextView(this);
            detail.setTypeface(Typeface.MONOSPACE);
            detail.setTextIsSelectable(true);
            detail.setVisibility(View.GONE);
            diagnosticButton(container, "查看当次日志", v -> {
                if (detail.getVisibility() == View.VISIBLE) {
                    detail.setVisibility(View.GONE);
                    detail.setText("");
                    ((Button) v).setText("查看当次日志");
                } else {
                    readCrashReport(dialog, recent, detail, (Button) v);
                }
            });
            diagnosticButton(container, "复制摘要", v -> DiagnosticLogManager.copyToClipboard(this, recent.summary()));
            diagnosticButton(container, "导出 / 分享当次日志", v -> readCrashReport(dialog, recent, null, null));
            container.addView(detail);
        }
        diagnosticButton(container, "导出 / 分享最新日志", v -> {
            if (requestDiagnosticLog(true, null)) dialog.dismiss();
        });
        if (startup) addRecoveryButtons(container);
        crashPromptDialog = dialog;
        dialog.setOnDismissListener(d -> {
            if (crashPromptDialog == d) crashPromptDialog = null;
            renderPatchBanner();
        });
        try {
            dialog.show();
            if (startup) DiagnosticLogManager.markCrashReportShown(
                    getApplicationContext(), pending.pendingExitTs, pending.pendingJavaCrashTs);
        } catch (RuntimeException ignored) {
            crashPromptDialog = null;
        }
    }

    private void readCrashReport(AlertDialog owner, RecentCrash recent, TextView preview, Button toggle) {
        if (!diagnosticUiReady() || owner != crashPromptDialog || !owner.isShowing()
                || EXPORT_UI_ACTIVE.get()) return;
        Object request = diagnostics.begin(null);
        if (request == null) return;
        File logs = new File(getApplicationContext().getFilesDir(), "logs");
        try {
            diagExecutor.execute(() -> {
                byte[] bytes = recent.verifiedBytes(logs);
                String text = null;
                if (bytes != null && preview != null) {
                    int limit = Math.min(32768, bytes.length);
                    text = new String(bytes, 0, limit, java.nio.charset.StandardCharsets.UTF_8)
                            + (bytes.length > limit ? "\n…仅预览前 32 KiB，导出可查看完整日志。" : "");
                }
                String display = text;
                boolean available = bytes != null;
                MAIN.post(() -> {
                    if (!diagnostics.finish(request)) return;
                    if (!diagnosticUiReady() || owner != crashPromptDialog || !owner.isShowing()) return;
                    if (!available) {
                        Toast.makeText(this, "当次日志已清理或无法核验，仍可复制摘要或导出最新日志。",
                                Toast.LENGTH_LONG).show();
                    } else if (preview != null) {
                        toggle.setText("收起当次日志");
                        preview.setText(display);
                        preview.setVisibility(View.VISIBLE);
                    } else if (!EXPORT_UI_ACTIVE.get()) {
                        owner.dismiss();
                        showExportActionChooserDialog(recent.report(logs), false, "text/plain",
                                "导出当次诊断日志", recent.summary(), 0, false, recent, null);
                    }
                });
            });
        } catch (RuntimeException rejected) {
            diagnostics.finish(request);
        }
    }

    // Recovery is exclusive to the original startup prompt, never a history action.
    private void addRecoveryButtons(LinearLayout container) {
        // Native pre-Lua rollback button when an automatic pre-import backup exists (M42/M45).
        if (SAVE_FLOW.hasBackup()) {
            Button rbBtn = new Button(this);
            rbBtn.setText("回滚上次导入的存档");
            rbBtn.setOnClickListener(v -> {
                if (v.isAttachedToWindow() && diagnosticUiReady()) confirmAndTriggerNativeRollback();
            });
            container.addView(rbBtn);
        }
        // Native LuaJIT interpreter safe-mode toggle button (Batch 49a).
        final boolean noJitActive = DiagnosticLogManager.isNoJitSafeModeEnabled(
                getApplicationContext().getFilesDir());
        Button jitBtn = new Button(this);
        jitBtn.setText(noJitActive ? "恢复开启 JIT 并重启" : "禁用 JIT 安全重启");
        jitBtn.setOnClickListener(v -> {
            if (!v.isAttachedToWindow() || !diagnosticUiReady()) return;
            boolean nextState = !noJitActive;
            boolean ok = DiagnosticLogManager.setNoJitSafeModeEnabled(
                    getApplicationContext().getFilesDir(), nextState);
            if (!ok) {
                Toast.makeText(TE4Activity.this, "切换安全模式失败", Toast.LENGTH_LONG).show();
                return;
            }
            if (crashPromptDialog != null && crashPromptDialog.isShowing()) {
                crashPromptDialog.dismiss();
            }
            if (!restartApplicationCleanly()) {
                Toast.makeText(TE4Activity.this,
                        nextState ? "已启用无 JIT 安全模式，请手动重启游戏" : "已恢复默认 JIT 模式，请手动重启游戏",
                        Toast.LENGTH_LONG).show();
            }
        });
        container.addView(jitBtn);
    }

    /** JNI entry. A user request with no saved event keeps the direct manual export flow. */
    public boolean exportAndShareDiagnosticLog() {
        return requestDiagnosticLog(false, null);
    }

    private boolean requestDiagnosticLog(boolean latestOnly, AlertDialog fatal) {
        if (ACTIVE_ACTIVITY_REF.get() != this || EXPORT_UI_ACTIVE.get()
                || (fatal == null ? savesExportInFlight.get() : !fatal.isShowing())) return false;
        Object request = diagnostics.begin(fatal);
        if (request == null) return false;
        final Context appCtx = getApplicationContext();
        try {
            diagExecutor.execute(() -> {
                try {
                    if (!latestOnly) {
                        RecentCrash saved;
                        try {
                            saved = DiagnosticLogManager.history(appCtx);
                        } catch (IOException | RuntimeException unavailable) {
                            postDiagnosticResult(request, fatal, null, null, true);
                            return;
                        }
                        if (saved != null) {
                            postDiagnosticResult(request, fatal, saved, null, true);
                            return;
                        }
                    }
                    postDiagnosticResult(request, fatal, null, DiagnosticLogManager.exportDiagnosticReport(appCtx, true, "manual"), false);
                } catch (Throwable failure) {
                    postDiagnosticResult(request, fatal, null, null, false);
                }
            });
            return true;
        } catch (RuntimeException rejected) {
            diagnostics.finish(request);
            return false;
        }
    }

    private void postDiagnosticResult(Object request, AlertDialog fatal, RecentCrash saved,
                                      DiagnosticLogManager.ExportResult report, boolean history) {
        MAIN.post(() -> {
            if (!diagnostics.deliver(request, fatal, fatal != null && fatal.isShowing(),
                    crashPromptDialog != null && crashPromptDialog.isShowing())) return;
            if (ACTIVE_ACTIVITY_REF.get() != this || !saveUiResumed || isFinishing() || isDestroyed()
                    || EXPORT_UI_ACTIVE.get()) return;
            if (history) {
                if (checkingStartupCrash || pendingStartupCrash != null) return;
                showCrashReportDialog(saved, null);
            } else if (report == null || report.file == null) {
                Toast.makeText(this, "导出诊断日志失败", Toast.LENGTH_SHORT).show();
            } else if (fatal != null || diagnosticUiReady()) {
                showExportActionChooserDialog(report.file, report.isExternal, "text/plain",
                        "导出诊断日志", report.previewText, 0, false, null, fatal);
            }
        });
    }

    /**
     * Packages ToME4 saves/profiles/settings into a ZIP archive on a background
     * thread and launches the Android system share chooser on the UI thread.
     * Safe to call from the SDL thread via JNI (non-blocking).
     */
    public boolean exportAndShareSavesArchive() {
        if (EXPORT_UI_ACTIVE.get()) {
            return false;
        }
        if (!savesExportInFlight.compareAndSet(false, true)) {
            return false;
        }
        ExecutorService exec = diagExecutor;
        if (exec == null || exec.isShutdown()) {
            savesExportInFlight.set(false);
            return false;
        }
        final Context appCtx = getApplicationContext();
        try {
            exec.execute(() -> {
                try {
                    final DiagnosticLogManager.ArchiveExportResult result =
                            DiagnosticLogManager.exportSavesArchive(appCtx);
                    if (isFinishing() || isDestroyed()) {
                        savesExportInFlight.set(false);
                        return;
                    }
                    runOnUiThread(() -> {
                        try {
                            if (isFinishing() || isDestroyed()) {
                                return;
                            }
                            if (result == null || result.status == DiagnosticLogManager.ArchiveStatus.IO_ERROR) {
                                Toast.makeText(TE4Activity.this, "导出存档失败", Toast.LENGTH_SHORT).show();
                                return;
                            }
                            if (result.status == DiagnosticLogManager.ArchiveStatus.CHANGED_DURING_EXPORT) {
                                Toast.makeText(TE4Activity.this, "存档正在写入中，请稍后重试", Toast.LENGTH_SHORT).show();
                                return;
                            }
                            if (result.status == DiagnosticLogManager.ArchiveStatus.LIMIT_EXCEEDED) {
                                Toast.makeText(TE4Activity.this, "存档体积或文件数超出上限", Toast.LENGTH_SHORT).show();
                                return;
                            }
                            if (result.status == DiagnosticLogManager.ArchiveStatus.EMPTY || result.file == null) {
                                Toast.makeText(TE4Activity.this, "暂无可导出的存档数据", Toast.LENGTH_SHORT).show();
                                return;
                            }
                            Toast.makeText(
                                    TE4Activity.this,
                                    "已打包存档: " + result.file.getName(),
                                    Toast.LENGTH_SHORT).show();
                            showExportActionChooserDialog(
                                    result.file,
                                    result.isExternal,
                                    "application/zip",
                                    "导出存档备份",
                                    null,
                                    result.fileCount,
                                    true, null, null);
                        } finally {
                            savesExportInFlight.set(false);
                        }
                    });
                } catch (Throwable ignored) {
                    savesExportInFlight.set(false);
                }
            });
            return true;
        } catch (RuntimeException ignored) {
            savesExportInFlight.set(false);
            return false;
        }
    }

    /**
     * Explicit engine health confirmation invoked from Lua once MainMenu or in-game
     * UI is interactive (M48/M50). Returns the actual deletion result.
     */
    public boolean confirmImportHealthy() {
        if (startupGateBlocking || ACTIVE_ACTIVITY_REF.get() != this) return false;
        Context appCtx = getApplicationContext();
        if (appCtx == null) {
            return false;
        }
        return DiagnosticLogManager.confirmHealthyStartup(appCtx.getFilesDir());
    }

    private void confirmAndTriggerNativeRollback() {
        if (requestRollbackSavesImport()) {
            if (crashPromptDialog != null) crashPromptDialog.dismiss();
        } else {
            Toast.makeText(this, "当前有任务正在运行，请稍后重试。", Toast.LENGTH_SHORT).show();
        }
    }

    private void showSaveResult(SaveStartup.State state) {
        startupGateDialog = new AlertDialog.Builder(this)
                .setTitle(state.result.applied ? "存档任务已完成"
                        : state.result.status == DiagnosticLogManager.ImportStatus.RECOVERED
                        ? "已恢复原数据" : "导入未生效")
                .setMessage(state.message())
                .setCancelable(false)
                .setPositiveButton("继续", (dialog, which) -> {
                    if (!currentStartup() || dialog != startupGateDialog || !SAVE_STARTUP.acknowledge(state)) return;
                    startupGateReason = StartupGateReason.SAVE_CHECK;
                    postStartupState();
                }).create();
        showSaveGateDialog();
    }

    private void showBlockingRecoveryFailedDialog(SaveStartup.State state) {
        startupGateDialog = new AlertDialog.Builder(this)
                .setTitle("存档任务未完成")
                .setMessage(state.message())
                .setCancelable(false)
                .setPositiveButton("重试", (dialog, which) -> {
                    if (!currentStartup() || dialog != startupGateDialog
                            || !SAVE_STARTUP.retry(getApplicationContext().getFilesDir(), state)) return;
                    startupGateReason = StartupGateReason.SAVE_CHECK;
                    postStartupState();
                })
                .setNegativeButton("退出应用", (dialog, which) -> {
                    if (!currentStartup() || dialog != startupGateDialog) return;
                    finishAffinity();
                    System.exit(0);
                }).create();
        showSaveGateDialog();
    }

    private void showSaveGateDialog() {
        try {
            startupGateDialog.show();
            guardSaveGateButtons(startupGateDialog);
        } catch (RuntimeException ignored) {
            startupGateDialog = null;
            finish();
        }
    }

    /**
     * Dedicated non-cancelable dialog when rollback is already staged
     * and automatic restart failed (M51): intentionally omits "Continue anyway" so the user
     * cannot play in the old process and lose progress on the next restart.
     */
    private void showBlockingRollbackStagedManualRestartDialog(final String message) {
        if (isFinishing() || isDestroyed()) {
            return;
        }
        if (startupGateDialog != null && startupGateDialog.isShowing()) {
            try {
                startupGateDialog.dismiss();
            } catch (Throwable ignored) {
            }
        }
        startupGateDialog = new AlertDialog.Builder(this)
                .setTitle("请重启游戏以完成恢复")
                .setMessage(message)
                .setCancelable(false)
                .setPositiveButton("重试重启", (d, which) -> {
                    if (!restartApplicationCleanly()) {
                        showBlockingRollbackStagedManualRestartDialog(message);
                    }
                })
                .setNegativeButton("退出应用", (d, which) -> {
                    finishAffinity();
                    System.exit(0);
                })
                .create();
        try {
            startupGateDialog.show();
            guardSaveGateButtons(startupGateDialog);
        } catch (RuntimeException ignored) {
            startupGateDialog = null;
            finish();
        }
    }

    private void showBlockingUnconfirmedImportDialog(final String extraNote) {
        if (isFinishing() || isDestroyed()) {
            return;
        }
        if (startupGateDialog != null && startupGateDialog.isShowing()) {
            try {
                startupGateDialog.dismiss();
            } catch (Throwable ignored) {
            }
        }
        String msg = "上次导入后未能稳定进入主菜单。恢复备份前请核对存档、档案和设置的替换范围。";
        if (extraNote != null && !extraNote.isEmpty()) {
            msg = msg + "\n\n" + extraNote;
        }
        startupGateDialog = new AlertDialog.Builder(this)
                .setTitle("上次导入存档后未能正常启动")
                .setMessage(msg)
                .setCancelable(false)
                .setPositiveButton("核对导入前备份", (d, which) -> {
                    if (startupGateDialog != d || ACTIVE_ACTIVITY_REF.get() != this) return;
                    if (!beginSaveFlow(Step.ROLLBACK, true)) {
                        showBlockingUnconfirmedImportDialog("当前有存档任务正在运行，请稍后重试。");
                    }
                })
                .setNeutralButton("仍继续启动", (d, which) -> {
                    if (startupGateDialog != d || ACTIVE_ACTIVITY_REF.get() != this) return;
                    if (!beginSaveFlow(Step.CONTINUE_GATE, true)) {
                        showBlockingUnconfirmedImportDialog("当前有存档任务正在运行，请稍后重试。");
                    }
                })
                .setNegativeButton("退出应用", (d, which) -> {
                    finishAffinity();
                    System.exit(0);
                })
                .create();
        try {
            startupGateDialog.show();
            guardSaveGateButtons(startupGateDialog);
        } catch (RuntimeException ignored) {
            startupGateDialog = null;
            finish();
        }
    }

    private void continueAfterSaveGate() {
        if (!SAVE_STARTUP.continued(SAVE_STARTUP.state())) {
            finish();
            return;
        }
        startupGateReason = StartupGateReason.SAVE_CHECK;
        renderStartup();
    }

    /** JNI reads a process snapshot only. Reopening always checks the actual task on the worker. */
    public boolean hasPendingSaveImport() { return SAVE_FLOW.pending(); }
    public boolean hasPendingSaveRollback() { return SAVE_FLOW.status() == SaveImportFlow.Status.ROLLBACK; }
    public boolean hasSaveImportPreview() { return SAVE_FLOW.status() == SaveImportFlow.Status.PREVIEW; }
    public boolean hasImportBackup() { return SAVE_FLOW.hasBackup(); }

    public boolean requestImportSavesArchive() { return beginSaveFlow(Step.IMPORT, false); }
    public boolean requestRollbackSavesImport() { return beginSaveFlow(Step.ROLLBACK, false); }
    public boolean requestReviewSaveImport() { return beginSaveFlow(Step.REVIEW, false); }

    private boolean beginSaveFlow(Step entry, boolean gate) {
        if (ACTIVE_ACTIVITY_REF.get() != this || isFinishing() || isDestroyed()
                || startupGateBlocking != gate || (gate && startupGateReason != StartupGateReason.ROLLBACK_GATE)
                || ADDON_IMPORT_ACTIVE_TOKEN.get() != 0 || PATCH_IMPORT_ACTIVE_TOKEN.get() != 0) return false;
        Page page = SAVE_FLOW.begin(entry, gate);
        if (page == null) return false;
        if (ADDON_IMPORT_ACTIVE_TOKEN.get() != 0 || PATCH_IMPORT_ACTIVE_TOKEN.get() != 0) {
            SAVE_FLOW.release(page);
            postSavePage();
            return false;
        }
        submitSaveWork(page, null);
        return true;
    }

    private void submitSaveWork(Page work, Uri uri) {
        if (android.os.Looper.myLooper() != android.os.Looper.getMainLooper()) {
            runOnUiThread(() -> submitSaveWork(work, uri));
            return;
        }
        if (SAVE_FLOW.page() != work || !work.busy()) return;
        TE4Activity active = ACTIVE_ACTIVITY_REF.get();
        if (active != null) active.renderSavePage();
        Context app = getApplicationContext();
        try {
            SAVE_IMPORT_EXECUTOR.execute(() -> {
                try {
                    SAVE_FLOW.execute(app.getFilesDir(), work,
                            uri == null ? null : () -> app.getContentResolver().openInputStream(uri));
                } catch (Throwable failure) {
                    SAVE_FLOW.failed(work);
                } finally {
                    postSavePage();
                }
            });
        } catch (RuntimeException rejected) {
            SAVE_FLOW.failed(work);
            postSavePage();
        }
    }

    private static void postSavePage() {
        // The process retains the page if no Activity is resumed. Never replay a superseded result.
        Page expected = SAVE_FLOW.page();
        new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> {
            TE4Activity active = ACTIVE_ACTIVITY_REF.get();
            if (active != null && SAVE_FLOW.page() == expected) active.renderSavePage(expected, false);
        });
    }

    private boolean ownsSavePage(Page page) {
        return page != null && page == SAVE_FLOW.page() && ACTIVE_ACTIVITY_REF.get() == this
                && saveUiResumed && !isFinishing() && !isDestroyed() && page.gate == startupGateBlocking
                && (!page.gate || startupGateReason == StartupGateReason.ROLLBACK_GATE);
    }

    private void dismissSavePage() {
        rememberSavePosition();
        saveReadingList = null;
        android.app.Dialog dialog = importPromptDialog;
        importPromptDialog = null;
        displayedSavePage = null;
        if (dialog != null) dialog.dismiss();
    }

    private void saveAction(Page page, Step action) {
        if (!ownsSavePage(page) || !page.allows(action)) return;
        Page next = SAVE_FLOW.advance(page, action);
        if (next != null && next.busy()) submitSaveWork(next, null);
        else renderSavePage();
    }

    private static int saveRequestCode(long token) {
        return REQ_IMPORT_SAVES + (int) (token % 10000);
    }

    @SuppressWarnings("deprecation")
    private void launchSavePicker(Page page) {
        Page picking = SAVE_FLOW.advance(page, Step.PICKING);
        if (picking == null) return;
        pendingPickerToken = picking.token;
        try {
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE);
            intent.setType("*/*");
            intent.putExtra(Intent.EXTRA_MIME_TYPES,
                    new String[]{"application/zip", "application/x-zip-compressed", "application/octet-stream"});
            startActivityForResult(intent, saveRequestCode(picking.token));
        } catch (RuntimeException failure) {
            pendingPickerToken = 0;
            SAVE_FLOW.pickerResult(picking.token, false);
            Toast.makeText(this, "无法打开文件选择器，请稍后重试。", Toast.LENGTH_LONG).show();
        }
    }

    private void renderSavePage() {
        renderSavePage(SAVE_FLOW.page(), false);
    }

    private void renderSavePage(Page page, boolean rebuild) {
        if (page == null) {
            dismissSavePage();
            if (startupNoticesPending) presentStartupNotices();
            presentStartupCrashIfIdle();
            renderPatchBanner();
            return;
        }
        if (!ownsSavePage(page) || (!rebuild && page == displayedSavePage)) return;
        if (rebuild && !page.hasDialog()) return;
        if (!page.hasDialog() && page.step != Step.RESTART) dismissSavePage();
        try {
            if (page.busy()) {
                TextView waiting = new TextView(this);
                waiting.setGravity(android.view.Gravity.CENTER);
                waiting.setTextSize(18);
                waiting.setText("正在核对存档任务，请稍候…");
                bindSaveDialog(page, waiting, null);
                return;
            }
            switch (page.step) {
                case LAUNCH:
                    launchSavePicker(page);
                    break;
                case PREVIEW:
                    showSavePage(page, page.review.isRollback ? "核对恢复备份范围" : "核对导入范围",
                            page.message, new String[]{"取消", page.gate ? "确认回滚并重启" : "确认暂存"},
                            new Step[]{Step.DISCARD, Step.CONFIRM});
                    break;
                case WAITING:
                    showSavePage(page, "已暂存，等待重启", "尚未生效。下次启动时将执行以下操作。\n" + page.message,
                            new String[]{"稍后重启", "撤销暂存", "立即重启"},
                            new Step[]{Step.CLOSE, Step.ASK_UNDO, Step.VERIFY_RESTART});
                    break;
                case ASK_UNDO:
                    showSavePage(page, "撤销本次暂存？",
                            (page.review.isRollback ? "取消下次启动时恢复备份。" : "取消下次启动时导入压缩包。")
                                    + "本机数据和原文件将保留。",
                            new String[]{"保留暂存", "撤销暂存"}, new Step[]{Step.WAITING, Step.UNDO});
                    break;
                case NOTICE:
                    showSavePage(page, "存档管理", page.message, new String[]{"确定"}, new Step[]{Step.CLOSE});
                    break;
                case RESTART:
                    if (!restartApplicationCleanly()) {
                        SAVE_FLOW.advance(page, page.gate ? Step.MANUAL : Step.WAITING);
                        renderSavePage();
                    }
                    break;
                case MANUAL:
                    showBlockingRollbackStagedManualRestartDialog(
                            "存档任务需要重启后核对生效。请重试重启，或退出后手动重新打开应用。");
                    break;
                case CONTINUED:
                    SAVE_FLOW.release(page);
                    continueAfterSaveGate();
                    break;
                case RETURN_GATE:
                    SAVE_FLOW.advance(page, Step.CLOSE);
                    showBlockingUnconfirmedImportDialog(page.message);
                    break;
                case PICKING:
                    if (pendingPickerToken != page.token) {
                        // A new Activity without the matching saved request cannot receive this result.
                        SAVE_FLOW.pickerResult(page.token, false);
                        Toast.makeText(this, "文件选择已取消，请重新选择。", Toast.LENGTH_SHORT).show();
                    }
                    break;
                default:
                    throw new IllegalStateException("Unknown save page");
            }
        } catch (RuntimeException failure) {
            dismissSavePage();
            if (page.gate || page.busy()) finish();
            else if (page.back() != null) {
                SAVE_FLOW.release(page);
                Toast.makeText(this, "无法显示核对页，请重新进入导入存档。", Toast.LENGTH_LONG).show();
            }
        }
    }

    private void rememberSavePosition() {
        ListView list = saveReadingList;
        if (displayedSavePage == null || list == null || list.getChildCount() == 0) return;
        TextView first = (TextView) list.getChildAt(0);
        android.text.Layout layout = first.getLayout();
        if (layout == null) return;
        int line = layout.getLineForVertical(Math.max(0, -first.getTop() - first.getTotalPaddingTop()));
        displayedSavePage.firstRow = list.getFirstVisiblePosition();
        displayedSavePage.firstCharacter = layout.getLineStart(line);
    }

    private void restoreSavePosition(Page page, ListView list) {
        if (page.firstRow == 0 && page.firstCharacter == 0) return;
        list.setSelectionFromTop(page.firstRow, 0);
        list.addOnLayoutChangeListener(new View.OnLayoutChangeListener() {
            @Override public void onLayoutChange(View v, int l, int t, int r, int b,
                    int oldL, int oldT, int oldR, int oldB) {
                list.removeOnLayoutChangeListener(this);
                if (saveReadingList != list || !ownsSavePage(page)) return;
                TextView first = (TextView) list.getChildAt(page.firstRow - list.getFirstVisiblePosition());
                if (first == null || first.getLayout() == null) return;
                android.text.Layout layout = first.getLayout();
                int line = layout.getLineForOffset(Math.min(page.firstCharacter, first.length()));
                // A wrapped row can exceed one viewport, so a bounded scroll delta is insufficient.
                list.setSelectionFromTop(page.firstRow, -layout.getLineTop(line));
            }
        });
    }

    private boolean readSaveKey(KeyEvent event) {
        ListView list = saveReadingList;
        if (list == null) return false;
        int line = Math.max(1, list.getHeight() / 8);
        int distance;
        switch (event.getKeyCode()) {
            case KeyEvent.KEYCODE_DPAD_UP: distance = -line; break;
            case KeyEvent.KEYCODE_DPAD_DOWN: distance = line; break;
            case KeyEvent.KEYCODE_PAGE_UP: distance = -7 * line; break;
            case KeyEvent.KEYCODE_PAGE_DOWN: distance = 7 * line; break;
            case KeyEvent.KEYCODE_MOVE_HOME:
                if (event.getAction() == KeyEvent.ACTION_DOWN) list.setSelectionFromTop(0, 0);
                return true;
            case KeyEvent.KEYCODE_MOVE_END:
                if (event.getAction() == KeyEvent.ACTION_DOWN) list.setSelectionFromTop(list.getCount() - 1, 0);
                return true;
            default: return false; // Left, right and Tab stay with the action row.
        }
        if (event.getAction() == KeyEvent.ACTION_DOWN) list.scrollListBy(distance);
        return true;
    }

    // Keep the same modal window across actions, including Back, until the task leaves the flow.
    private android.app.Dialog saveDialog() {
        if (importPromptDialog == null) {
            importPromptDialog = new android.app.Dialog(this) {
                @Override public void cancel() {
                    Page page = displayedSavePage;
                    if (this == importPromptDialog && page != null) saveAction(page, page.back());
                }

                @Override public boolean dispatchKeyEvent(KeyEvent event) {
                    return readSaveKey(event) || super.dispatchKeyEvent(event);
                }
            };
            importPromptDialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
            importPromptDialog.setCanceledOnTouchOutside(false);
        }
        return importPromptDialog;
    }

    private void bindSaveDialog(Page page, View body, ListView list) {
        android.app.Dialog dialog = saveDialog();
        displayedSavePage = page;
        saveReadingList = list;
        dialog.setCancelable(page.back() != null);
        dialog.setContentView(body);
        if (!dialog.isShowing()) dialog.show();
        dialog.getWindow().setLayout(-1, -1);
    }

    // Consume the whole physical sequence. Native Button must never see a dangling UP and
    // synthesize a second click. Accessibility can still invoke performClick independently.
    private static void guardSaveButton(Button button, SaveImportFlow.PageInput input, Step action) {
        SaveImportFlow.ShortPress press = new SaveImportFlow.ShortPress(input, action,
                ViewConfiguration.getLongPressTimeout(),
                ViewConfiguration.get(button.getContext()).getScaledTouchSlop());
        button.setLongClickable(false);
        button.setOnFocusChangeListener((v, focused) -> {
            if (!focused) {
                press.cancel();
                v.setPressed(false);
            }
        });
        button.setOnTouchListener((v, event) -> {
            int kind = event.getActionMasked();
            boolean click = false;
            boolean canceled = Build.VERSION.SDK_INT >= 33 && (event.getFlags() & MotionEvent.FLAG_CANCELED) != 0;
            if (!canceled && (kind == MotionEvent.ACTION_DOWN || kind == MotionEvent.ACTION_MOVE
                    || kind == MotionEvent.ACTION_UP)) {
                int pointer = event.getPointerId(0);
                long down = event.getDownTime();
                if (kind == MotionEvent.ACTION_DOWN) {
                    press.touchDown(pointer, down, event.getX(), event.getY());
                }
                // A batched move can leave and re-enter the button before dispatch.
                for (int i = 0; i < event.getHistorySize() && press.pressed(); i++) {
                    press.sample(pointer, event.getPointerCount(), down, event.getHistoricalEventTime(i),
                            event.getHistoricalX(i), event.getHistoricalY(i), v.getWidth(), v.getHeight(), false);
                }
                click = press.sample(pointer, event.getPointerCount(), down, event.getEventTime(),
                        event.getX(), event.getY(), v.getWidth(), v.getHeight(), kind == MotionEvent.ACTION_UP);
            } else {
                // Includes CANCEL and both pointer transitions, even if the extra finger lifts immediately.
                press.cancel();
            }
            v.setPressed(press.pressed());
            if (click) v.performClick();
            return true;
        });
        button.setOnKeyListener((v, key, event) -> {
            switch (key) {
                case KeyEvent.KEYCODE_ENTER:
                case KeyEvent.KEYCODE_NUMPAD_ENTER:
                case KeyEvent.KEYCODE_DPAD_CENTER:
                case KeyEvent.KEYCODE_SPACE:
                case KeyEvent.KEYCODE_BUTTON_A:
                    boolean click = press.key(key, event.getDownTime(), event.getEventTime(),
                            event.getAction() == KeyEvent.ACTION_UP, event.getRepeatCount(),
                            event.isCanceled() || event.isLongPress() || event.getAction() == KeyEvent.ACTION_MULTIPLE);
                    v.setPressed(press.pressed());
                    if (click) v.performClick();
                    return true;
                default: return false;
            }
        });
    }

    private static void guardSaveGateButtons(AlertDialog dialog) {
        SaveImportFlow.PageInput input = new SaveImportFlow.PageInput(android.os.SystemClock.uptimeMillis(),
                ViewConfiguration.getDoubleTapTimeout());
        for (int id : new int[]{AlertDialog.BUTTON_POSITIVE, AlertDialog.BUTTON_NEGATIVE, AlertDialog.BUTTON_NEUTRAL}) {
            Button button = dialog.getButton(id);
            if (button == null || button.getVisibility() != View.VISIBLE) continue;
            guardSaveButton(button, input, Step.CONFIRM);
            for (android.view.ViewParent parent = button.getParent(); parent instanceof android.view.ViewGroup;
                    parent = parent.getParent()) {
                ((android.view.ViewGroup) parent).setMotionEventSplittingEnabled(false);
            }
        }
    }

    // A recycled, wrapping list keeps long rosters out of the fixed action row.
    private void showSavePage(Page page, String title, String message, String[] labels, Step[] actions) {
        Context context = saveDialog().getContext();
        SaveImportFlow.PageInput input = new SaveImportFlow.PageInput(android.os.SystemClock.uptimeMillis(),
                ViewConfiguration.getDoubleTapTimeout());
        int pad = (int) (12 * getResources().getDisplayMetrics().density);
        LinearLayout body = new LinearLayout(context);
        body.setMotionEventSplittingEnabled(false);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(pad, pad, pad, pad);
        ListView list = new ListView(context);
        list.setDivider(null);
        String[] lines = (title + "\n" + message).split("\n");
        list.setAdapter(new android.widget.ArrayAdapter<String>(context, android.R.layout.simple_list_item_1, lines) {
            @Override public View getView(int index, View convert, android.view.ViewGroup parent) {
                TextView label = convert instanceof TextView ? (TextView) convert : new TextView(context);
                label.setText(getItem(index));
                label.setTextSize(index == 0 ? 20 : 16);
                label.setTypeface(Typeface.DEFAULT, index == 0 ? Typeface.BOLD : Typeface.NORMAL);
                label.setPadding(pad, pad / 3, pad, pad / 3);
                return label;
            }
        });
        list.setFocusable(false);
        list.setClickable(false);
        body.addView(list, new LinearLayout.LayoutParams(-1, 0, 1));
        LinearLayout row = new LinearLayout(context);
        row.setMotionEventSplittingEnabled(false);
        for (int i = 0; i < labels.length; i++) {
            Step action = actions[i];
            Button button = new Button(context);
            button.setText(labels[i]);
            button.setMaxLines(2);
            button.setPadding(pad / 3, 0, pad / 3, 0);
            int maxPixels = (int) android.util.TypedValue.applyDimension(
                    android.util.TypedValue.COMPLEX_UNIT_SP, 18, getResources().getDisplayMetrics());
            button.setAutoSizeTextTypeUniformWithConfiguration(pad, Math.max(pad + 1, maxPixels), 1,
                    android.util.TypedValue.COMPLEX_UNIT_PX);
            guardSaveButton(button, input, action);
            button.setOnClickListener(v -> {
                // Also cover accessibility clicks that do not deliver a MotionEvent.
                if (saveReadingList == list && input.accepts(action, android.os.SystemClock.uptimeMillis(), 0)) {
                    saveAction(page, action);
                }
            });
            row.addView(button, new LinearLayout.LayoutParams(0, -1, 1));
        }
        body.addView(row, new LinearLayout.LayoutParams(-1, pad * 5));
        bindSaveDialog(page, body, list);
        restoreSavePosition(page, list);
        row.getChildAt(0).requestFocus();
    }

    /**
     * Opens the Android SAF document picker for importing one or more .teaa / .teaac / .zip
     * addon/DLC files into {@code <filesDir>/game/addons/}.
     * Does not set EXTRA_MIME_TYPES so custom .teaa/.teaac files remain selectable in all pickers.
     */
    @SuppressWarnings("deprecation")
    public boolean requestImportAddons() {
        if (isFinishing() || isDestroyed()) {
            return false;
        }
        if (SAVE_IMPORT_ACTIVE_TOKEN.get() != 0L || PATCH_IMPORT_ACTIVE_TOKEN.get() != 0L) {
            return false;
        }
        final long token = ADDON_IMPORT_NEXT_TOKEN.getAndIncrement();
        if (!ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(0L, token)) {
            return false;
        }
        if (SAVE_IMPORT_ACTIVE_TOKEN.get() != 0L || PATCH_IMPORT_ACTIVE_TOKEN.get() != 0L) {
            ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
            return false;
        }
        pendingAddonPickerToken = token;
        try {
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) {
                    if (pendingAddonPickerToken == token) {
                        pendingAddonPickerToken = 0L;
                    }
                    ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
                    return;
                }
                try {
                    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType("*/*");
                    intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
                    startActivityForResult(intent, REQ_IMPORT_ADDONS);
                } catch (RuntimeException e) {
                    if (pendingAddonPickerToken == token) {
                        pendingAddonPickerToken = 0L;
                    }
                    ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
                    Toast.makeText(TE4Activity.this, "无法打开文件选择器", Toast.LENGTH_SHORT).show();
                }
            });
            return true;
        } catch (RuntimeException ignored) {
            if (pendingAddonPickerToken == token) {
                pendingAddonPickerToken = 0L;
            }
            ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
            return false;
        }
    }

    public String listUserImportedAddons() {
        Context appCtx = getApplicationContext();
        if (appCtx == null) {
            return "";
        }
        List<String> files = AddonImportManager.listUserImportedAddons(appCtx.getFilesDir());
        if (files.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < files.size(); i++) {
            if (i > 0) sb.append('\n');
            sb.append(files.get(i));
        }
        return sb.toString();
    }

    public boolean deleteUserImportedAddon(String filename) {
        Context appCtx = getApplicationContext();
        if (appCtx == null || filename == null) {
            return false;
        }
        if (ADDON_IMPORT_ACTIVE_TOKEN.get() != 0L
                || SAVE_IMPORT_ACTIVE_TOKEN.get() != 0L
                || PATCH_IMPORT_ACTIVE_TOKEN.get() != 0L) {
            return false;
        }
        synchronized (ADDON_FILE_IO_LOCK) {
            if (ADDON_IMPORT_ACTIVE_TOKEN.get() != 0L
                    || SAVE_IMPORT_ACTIVE_TOKEN.get() != 0L
                    || PATCH_IMPORT_ACTIVE_TOKEN.get() != 0L) {
                return false;
            }
            boolean deleted = AddonImportManager.deleteUserImportedAddon(appCtx.getFilesDir(), filename);
            if (deleted) {
                ADDON_IMPORT_GENERATION.incrementAndGet();
            }
            return deleted;
        }
    }

    public int getAddonImportGeneration() {
        return (int) ADDON_IMPORT_GENERATION.get();
    }

    private static boolean isAllowedExportSourceFile(Context appCtx, File candidate) {
        if (appCtx == null || candidate == null) return false;
        try {
            if (!java.nio.file.Files.isRegularFile(candidate.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)
                    || java.nio.file.Files.isSymbolicLink(candidate.toPath())) {
                return false;
            }
            java.nio.file.Path canon = candidate.getCanonicalFile().toPath();
            File[] roots = new File[] {
                    appCtx.getFilesDir(),
                    appCtx.getExternalFilesDir(null),
                    appCtx.getCacheDir()
            };
            for (File root : roots) {
                if (root != null) {
                    java.nio.file.Path rootCanon = root.getCanonicalFile().toPath();
                    if (canon.startsWith(rootCanon)) {
                        return true;
                    }
                }
            }
        } catch (IOException | RuntimeException ignored) {
        }
        return false;
    }

    @SuppressWarnings("deprecation")
    private void showExportActionChooserDialog(
            final File file,
            final boolean isExternal,
            final String mimeType,
            final String title,
            final String logSummary,
            final int saveFileCount,
            final boolean isArchive,
            final RecentCrash recent,
            final AlertDialog fatal) {
        if (!diagnostics.owns(fatal) || ACTIVE_ACTIVITY_REF.get() != this) return;
        if (isFinishing() || isDestroyed() || file == null || !file.isFile()) {
            if (recent != null) Toast.makeText(this, "当次日志已失效，仍可回看摘要。", Toast.LENGTH_LONG).show();
            return;
        }
        if (!EXPORT_UI_ACTIVE.compareAndSet(false, true)) {
            Toast.makeText(this, "已有导出操作正在进行，请稍候", Toast.LENGTH_SHORT).show();
            return;
        }
        if (exportChooserDialog != null && exportChooserDialog.isShowing()) {
            try {
                exportChooserDialog.dismiss();
            } catch (Throwable ignored) {
            }
        }
        final AtomicBoolean launchedSaf = new AtomicBoolean(false);
        String sizeDesc = formatBytesHuman(file.length());
        String msg = "文件：" + file.getName() + "（" + sizeDesc + "）\n\n请选择导出方式：可直接保存到设备存储（如下载目录），或通过其他应用分享。";
        exportChooserDialog = new AlertDialog.Builder(this)
                .setTitle(title)
                .setMessage(msg)
                .setPositiveButton("保存到设备", (d, which) -> {
                    if (exportChooserDialog != d || ACTIVE_ACTIVITY_REF.get() != this
                            || !diagnostics.owns(fatal) || (fatal != null && !fatal.isShowing())) return;
                    launchedSaf.set(true);
                    launchSaveExportDocumentPicker(file, mimeType, isArchive ? "saves" : "log", recent);
                })
                .setNeutralButton("通过应用分享", (d, which) -> {
                    if (exportChooserDialog != d || ACTIVE_ACTIVITY_REF.get() != this
                            || !diagnostics.owns(fatal) || (fatal != null && !fatal.isShowing())) return;
                    if (isArchive) {
                        DiagnosticLogManager.shareArchiveFile(TE4Activity.this, file, isExternal, saveFileCount);
                    } else if (recent == null) {
                        DiagnosticLogManager.shareLogFile(TE4Activity.this, file, isExternal, logSummary);
                    }
                })
                .setNegativeButton("取消", null)
                .create();
        if (recent != null) {
            // Keep cancellation and fatal preemption available during background verification.
            AlertDialog owner = exportChooserDialog;
            owner.setOnShowListener(d -> owner.getButton(AlertDialog.BUTTON_NEUTRAL)
                    .setOnClickListener(v -> shareRecentReport(owner, recent)));
        }
        exportChooserDialog.setOnDismissListener(d -> {
            if (exportChooserDialog != d) return;
            exportChooserDialog = null;
            if (!launchedSaf.get()) EXPORT_UI_ACTIVE.set(false);
        });
        try {
            exportChooserDialog.show();
        } catch (RuntimeException ignored) {
            exportChooserDialog = null;
            EXPORT_UI_ACTIVE.set(false);
        }
    }

    private void shareRecentReport(AlertDialog owner, RecentCrash recent) {
        if (owner != exportChooserDialog || !owner.isShowing() || !diagnosticUiReady()) return;
        Object request = diagnostics.begin(null);
        if (request == null) return;
        File logs = new File(getApplicationContext().getFilesDir(), "logs");
        try {
            diagExecutor.execute(() -> {
                RecentCrash.Share snapshot = recent.prepareShare(logs);
                MAIN.post(() -> {
                    if (!diagnostics.finish(request) || owner != exportChooserDialog
                            || !owner.isShowing() || !diagnosticUiReady()) return;
                    if (snapshot == null) {
                        Toast.makeText(this, "当次日志已变化或失效，未分享。仍可回看摘要。", Toast.LENGTH_LONG).show();
                        return;
                    }
                    owner.dismiss();
                    DiagnosticLogManager.shareCrash(this, snapshot, recent.summary());
                });
            });
        } catch (RuntimeException rejected) {
            diagnostics.finish(request);
            Toast.makeText(this, "无法核验当次日志，请稍后重试。", Toast.LENGTH_LONG).show();
        }
    }

    @SuppressWarnings("deprecation")
    private void launchSaveExportDocumentPicker(File file, String mimeType, String exportKind, RecentCrash recent) {
        if (isFinishing() || isDestroyed() || file == null || !file.isFile()) {
            if (recent != null) Toast.makeText(this, "当次日志已失效，仍可回看摘要。", Toast.LENGTH_LONG).show();
            EXPORT_UI_ACTIVE.set(false);
            return;
        }
        pendingExportSaveFile = file;
        pendingExportSaveName = file.getName();
        pendingExportSaveKind = recent == null ? exportKind : "recent";
        try {
            pendingCrashReceipt = recent == null ? null : recent.receipt();
            Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE);
            intent.setType(mimeType != null ? mimeType : "application/octet-stream");
            intent.putExtra(Intent.EXTRA_TITLE, file.getName());
            startActivityForResult(intent, documents.begin("log".equals(exportKind)));
        } catch (IOException | RuntimeException e) {
            pendingCrashReceipt = null;
            documents.consume(documents.pending());
            pendingExportSaveFile = null;
            pendingExportSaveName = null;
            pendingExportSaveKind = null;
            EXPORT_UI_ACTIVE.set(false);
            Toast.makeText(this, "无法打开系统保存界面，请改用「通过应用分享」", Toast.LENGTH_LONG).show();
        }
    }

    private static void deleteOrphanExportDocumentQuietly(Context appCtx, Uri dstUri) {
        if (appCtx == null || dstUri == null) return;
        try {
            DocumentsContract.deleteDocument(appCtx.getContentResolver(), dstUri);
        } catch (Throwable ignored) {
        }
    }

    private void handleSaveExportDocumentResult(int resultCode, Intent data) {
        final File srcFile = pendingExportSaveFile;
        final String fallbackName = pendingExportSaveName;
        final byte[] receipt = pendingCrashReceipt;
        final boolean recent = receipt != null || "recent".equals(pendingExportSaveKind) || RecentCrash.isReport(srcFile);
        pendingCrashReceipt = null;
        pendingExportSaveFile = null;
        pendingExportSaveName = null;
        pendingExportSaveKind = null;
        if (resultCode != RESULT_OK || data == null || data.getData() == null) {
            EXPORT_UI_ACTIVE.set(false);
            return;
        }
        final Uri dstUri = data.getData();
        final Context appCtx = getApplicationContext();
        if (srcFile == null || !isAllowedExportSourceFile(appCtx, srcFile)) {
            if (!recent) deleteOrphanExportDocumentQuietly(appCtx, dstUri);
            EXPORT_UI_ACTIVE.set(false);
            Toast.makeText(this, "保存失败：导出源文件已失效，请重新导出", Toast.LENGTH_LONG).show();
            return;
        }
        ExecutorService exec = diagExecutor;
        if (exec == null || exec.isShutdown()) {
            if (!recent) deleteOrphanExportDocumentQuietly(appCtx, dstUri);
            EXPORT_UI_ACTIVE.set(false);
            Toast.makeText(this, "保存失败：后台任务不可用", Toast.LENGTH_SHORT).show();
            return;
        }
        exportCopyTaskQueued.set(true);
        pendingExportCopyUri = recent ? null : dstUri;
        try {
            exec.execute(() -> {
                exportCopyTaskQueued.set(false);
                if (pendingExportCopyUri == dstUri) {
                    pendingExportCopyUri = null;
                }
                boolean ok = false;
                String savedName = fallbackName;
                boolean invalid = false;
                try {
                    DiagnosticLogManager.writeDocument(srcFile, new File(appCtx.getFilesDir(), "logs"),
                            recent, receipt, () -> appCtx.getContentResolver().openOutputStream(dstUri, "wt"));
                    String queried = queryDisplayName(appCtx, dstUri);
                    if (queried != null && !"unknown".equals(queried)) savedName = queried;
                    ok = true;
                } catch (RecentCrash.Invalid mismatch) {
                    invalid = true;
                } catch (Throwable ignored) {
                    ok = false;
                } finally {
                    if (!ok && !invalid) deleteOrphanExportDocumentQuietly(appCtx, dstUri);
                    EXPORT_UI_ACTIVE.set(false);
                }
                final boolean finalOk = ok;
                final boolean changed = invalid;
                final String finalName = savedName != null ? savedName : srcFile.getName();
                runOnUiThread(() -> {
                    if (ACTIVE_ACTIVITY_REF.get() == this && !isFinishing() && !isDestroyed()) {
                        Toast.makeText(
                                TE4Activity.this,
                                finalOk ? ("已保存到设备: " + finalName)
                                        : changed ? "当次日志已变化或失效，未写入目标文件。仍可回看摘要。"
                                        : "保存文件失败，请检查存储空间或重试",
                                Toast.LENGTH_LONG).show();
                    }
                });
            });
        } catch (RuntimeException e) {
            exportCopyTaskQueued.set(false);
            if (pendingExportCopyUri == dstUri) {
                pendingExportCopyUri = null;
            }
            if (!recent) deleteOrphanExportDocumentQuietly(appCtx, dstUri);
            EXPORT_UI_ACTIVE.set(false);
            Toast.makeText(this, "保存失败：无法调度后台写入任务", Toast.LENGTH_LONG).show();
        }
    }

    private static String formatBytesHuman(long bytes) {
        if (bytes >= 1024L * 1024L) {
            return String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0));
        }
        if (bytes >= 1024L) {
            return String.format(Locale.US, "%.1f KB", bytes / 1024.0);
        }
        return bytes + " B";
    }

    private static final class OpenableMeta {
        final String displayName;
        final long sizeBytes;

        OpenableMeta(String displayName, long sizeBytes) {
            this.displayName = displayName != null ? displayName : "unknown";
            this.sizeBytes = sizeBytes;
        }
    }

    private static OpenableMeta queryOpenableMeta(Context ctx, Uri uri) {
        String displayName = null;
        long size = -1L;
        if (ctx != null && uri != null) {
            Cursor cursor = null;
            try {
                cursor = ctx.getContentResolver().query(
                        uri,
                        new String[] { OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE },
                        null, null, null);
                if (cursor != null && cursor.moveToFirst()) {
                    int nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                    if (nameIdx >= 0) {
                        String n = cursor.getString(nameIdx);
                        if (n != null && !n.trim().isEmpty()) {
                            displayName = n.trim();
                        }
                    }
                    int sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE);
                    if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        size = cursor.getLong(sizeIdx);
                    }
                }
            } catch (RuntimeException ignored) {
            } finally {
                if (cursor != null) {
                    try {
                        cursor.close();
                    } catch (RuntimeException ignored) {
                    }
                }
            }
        }
        if (displayName == null) {
            displayName = queryDisplayName(ctx, uri);
        }
        return new OpenableMeta(displayName, size);
    }

    private static String queryDisplayName(Context ctx, Uri uri) {
        if (ctx != null && uri != null) {
            Cursor cursor = null;
            try {
                cursor = ctx.getContentResolver().query(
                        uri, new String[] { OpenableColumns.DISPLAY_NAME }, null, null, null);
                if (cursor != null && cursor.moveToFirst()) {
                    int idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                    if (idx >= 0) {
                        String name = cursor.getString(idx);
                        if (name != null && !name.trim().isEmpty()) {
                            return name.trim();
                        }
                    }
                }
            } catch (RuntimeException ignored) {
            } finally {
                if (cursor != null) {
                    try {
                        cursor.close();
                    } catch (RuntimeException ignored) {
                    }
                }
            }
            String last = uri.getLastPathSegment();
            if (last != null && !last.trim().isEmpty()) {
                int slash = last.lastIndexOf('/');
                int colon = last.lastIndexOf(':');
                int sep = Math.max(slash, colon);
                String tail = sep >= 0 ? last.substring(sep + 1) : last;
                if (!tail.trim().isEmpty()) {
                    return tail.trim();
                }
            }
        }
        return "unknown";
    }

    @SuppressWarnings("deprecation")
    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        if (!surfaceReleased && (requestCode == REQ_IMPORT_ASSETS_PAK || requestCode == REQ_IMPORT_PATCH)) {
            if (ACTIVE_ACTIVITY_REF.get() != this) return;
            boolean base = requestCode == REQ_IMPORT_ASSETS_PAK;
            long token = base ? pendingAssetsPickerToken : pendingPatchPickerToken;
            if (token == 0 || !PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0)) return;
            if (base) pendingAssetsPickerToken = 0;
            else pendingPatchPickerToken = 0;
            startupSelection = resultCode == RESULT_OK && data != null ? data.getData() : null;
            startupSelectionIsBase = base;
            renderStartup();
            return;
        }
        if (requestCode == REQ_IMPORT_ADDONS) {
            handleAddonPickerResult(resultCode, data);
            return;
        }
        if (requestCode == REQ_IMPORT_PATCH) {
            handlePatchPickerResult(resultCode, data);
            return;
        }
        if (requestCode == REQ_IMPORT_ASSETS_PAK) {
            handleAssetsPakPickerResult(resultCode, data);
            return;
        }
        if (requestCode >= REQ_SAVE_EXPORT_DOCUMENT && requestCode < REQ_IMPORT_SAVES) {
            if (ACTIVE_ACTIVITY_REF.get() != this || !documents.consume(requestCode)) return;
            handleSaveExportDocumentResult(resultCode, data);
            return;
        }
        if (requestCode < REQ_IMPORT_SAVES || requestCode >= REQ_IMPORT_SAVES + 10000) {
            super.onActivityResult(requestCode, resultCode, data);
            return;
        }
        long token = pendingPickerToken;
        if (token == 0 || requestCode != saveRequestCode(token) || ACTIVE_ACTIVITY_REF.get() != this) return;
        pendingPickerToken = 0;
        Uri uri = resultCode == RESULT_OK && data != null ? data.getData() : null;
        Page work = SAVE_FLOW.pickerResult(token, uri != null);
        if (work != null) submitSaveWork(work, uri);
    }

    private void handleAddonPickerResult(int resultCode, Intent data) {
        final long token = pendingAddonPickerToken;
        pendingAddonPickerToken = 0L;
        if (token == 0L || token != ADDON_IMPORT_ACTIVE_TOKEN.get()) {
            return;
        }
        if (resultCode != RESULT_OK || data == null) {
            ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
            return;
        }
        final List<Uri> uris = new ArrayList<>();
        ClipData clip = data.getClipData();
        if (clip != null && clip.getItemCount() > 0) {
            for (int i = 0; i < clip.getItemCount(); i++) {
                ClipData.Item item = clip.getItemAt(i);
                if (item != null && item.getUri() != null) {
                    uris.add(item.getUri());
                }
            }
        } else if (data.getData() != null) {
            uris.add(data.getData());
        }
        if (uris.isEmpty()) {
            ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
            return;
        }
        final Context appCtx = getApplicationContext();
        try {
            // Execute display-name queries and archive I/O on the shared serialized executor off the UI thread (N2/N3).
            SAVE_IMPORT_EXECUTOR.execute(() -> {
                AddonImportManager.BatchImportResult res;
                try {
                    final List<AddonImportManager.InputSource> sources = new ArrayList<>(uris.size());
                    for (final Uri uri : uris) {
                        final String displayName = queryDisplayName(appCtx, uri);
                        sources.add(new AddonImportManager.InputSource() {
                            @Override
                            public String getDisplayName() {
                                return displayName;
                            }

                            @Override
                            public InputStream openStream() throws IOException {
                                try {
                                    return appCtx.getContentResolver().openInputStream(uri);
                                } catch (RuntimeException e) {
                                    throw new IOException(e.getMessage(), e);
                                }
                            }
                        });
                    }
                    synchronized (ADDON_FILE_IO_LOCK) {
                        res = AddonImportManager.importAddons(appCtx.getFilesDir(), sources);
                        if (res != null && res.getImportedCount() > 0) {
                            ADDON_IMPORT_GENERATION.incrementAndGet();
                        }
                    }
                } catch (Throwable t) {
                    List<AddonImportManager.ImportEntryResult> errList = new ArrayList<>();
                    errList.add(new AddonImportManager.ImportEntryResult(
                            "import", AddonImportManager.Status.IO_ERROR, null, null, t.getMessage()));
                    res = new AddonImportManager.BatchImportResult(errList);
                } finally {
                    ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
                }
                deliverAddonImportResultToActiveActivity(res);
            });
        } catch (RuntimeException ignored) {
            ADDON_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
        }
    }

    private static void deliverAddonImportResultToActiveActivity(
            final AddonImportManager.BatchImportResult res) {
        final TE4Activity target = ACTIVE_ACTIVITY_REF.get();
        if (target == null || target.isFinishing() || target.isDestroyed()) {
            return;
        }
        try {
            target.runOnUiThread(() -> target.showAddonImportResultDialog(res));
        } catch (RuntimeException ignored) {
        }
    }

    private void showAddonImportResultDialog(AddonImportManager.BatchImportResult res) {
        if (isFinishing() || isDestroyed() || res == null) {
            return;
        }
        if (addonImportDialog != null && addonImportDialog.isShowing()) {
            try {
                addonImportDialog.dismiss();
            } catch (Throwable ignored) {
            }
        }
        int imported = res.getImportedCount();
        int failed = res.getFailedCount();
        StringBuilder sb = new StringBuilder();
        if (imported > 0) {
            sb.append("成功导入 / 更新 ").append(imported).append(" 个插件或 DLC：\n");
            for (AddonImportManager.ImportEntryResult item : res.items) {
                if (item.status == AddonImportManager.Status.OK) {
                    sb.append("• ").append(item.installedFilename);
                    if (!item.replacedFiles.isEmpty()) {
                        sb.append("（已替换旧版：");
                        for (int i = 0; i < item.replacedFiles.size(); i++) {
                            if (i > 0) sb.append(", ");
                            sb.append(item.replacedFiles.get(i));
                        }
                        sb.append("）");
                    }
                    if (item.detail != null && !item.detail.isEmpty()) {
                        sb.append("\n  注意：").append(item.detail);
                    }
                    sb.append('\n');
                }
            }
        }
        if (failed > 0) {
            if (sb.length() > 0) sb.append('\n');
            sb.append("跳过 / 失败 ").append(failed).append(" 项：\n");
            for (AddonImportManager.ImportEntryResult item : res.items) {
                if (item.status != AddonImportManager.Status.OK) {
                    sb.append("• ").append(item.sourceName).append("：")
                            .append(describeAddonFailure(item.status)).append('\n');
                }
            }
        }
        if (imported > 0) {
            sb.append("\n建议重启游戏使新导入的插件 / DLC 生效。");
        }
        AlertDialog.Builder builder = new AlertDialog.Builder(this)
                .setTitle(imported > 0 ? "插件 / DLC 导入完成" : "插件 / DLC 导入失败")
                .setMessage(sb.toString().trim());
        if (imported > 0) {
            builder.setPositiveButton("立即重启生效", (d, which) -> restartApplicationCleanly())
                    .setNegativeButton("稍后重启", null);
        } else {
            builder.setPositiveButton("确定", null);
        }
        addonImportDialog = builder.create();
        try {
            addonImportDialog.show();
        } catch (RuntimeException ignored) {
            addonImportDialog = null;
        }
    }

    private static String describeAddonFailure(AddonImportManager.Status status) {
        if (status == null) return "未知错误";
        switch (status) {
            case CONFLICT:
                return "目标文件已存在且包含不同或额外的插件内容，已拒绝覆盖以保护现有插件";
            case NOT_ADDON:
                return "不是有效的 ToME4 插件或 DLC（需包含有效的 init.lua：short_name、for_module 与 version）";
            case INVALID_ARCHIVE:
                return "压缩包损坏或不完整";
            case INVALID_ENTRIES:
                return "压缩包包含非法路径、目录头不一致或重复冲突条目";
            case LIMIT_EXCEEDED:
                return "文件体积或条目数超出安全上限";
            case IO_ERROR:
            default:
                return "读取或写入文件失败";
        }
    }

    private boolean restartApplicationCleanly() {
        Intent launch = null;
        try {
            launch = getPackageManager().getLaunchIntentForPackage(getPackageName());
        } catch (RuntimeException ignored) {
        }
        if (launch != null) {
            try {
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
                startActivity(launch);
                finishAffinity();
                System.exit(0);
                return true;
            } catch (RuntimeException ignored) {
            }
        }
        Toast.makeText(this, "无法自动重启，请手动关闭并重新打开应用以使更改生效。", Toast.LENGTH_LONG).show();
        return false;
    }

    private void dismissAndReleaseFatalGraphicsWait() {
        AlertDialog dialog = diagnostics.window();
        diagnostics.close();
        if (dialog != null) {
            try { dialog.dismiss(); } catch (RuntimeException ignored) {}
        }
    }

    private void preemptDiagnosticUi() {
        clearPatchBanner();
        if (crashPromptDialog != null) crashPromptDialog.dismiss();
        if (patchNoticeDialog != null) patchNoticeDialog.dismiss();
        if (exportChooserDialog != null && exportChooserDialog.isShowing()) {
            exportChooserDialog.dismiss();
            exportChooserDialog = null;
            if (documents.pending() == 0) EXPORT_UI_ACTIVE.set(false);
        }
    }

    /**
     * Invoked from native C (SDL thread) when Vulkan/SDL_GPU initialization
     * fails fatally at startup. Displays a non-cancelable native dialog with
     * diagnostic log export/share and exit actions instead of a silent black-screen
     * crash, blocking the calling SDL thread until the user chooses to exit or
     * the Activity is destroyed (M3).
     */
    public static void reportFatalGraphicsError(final String reason) {
        final TE4Activity act = ACTIVE_ACTIVITY_REF.get();
        if (act == null || act.isFinishing() || act.isDestroyed()) {
            return;
        }
        final String safeReason = (reason != null && !reason.trim().isEmpty())
                ? reason.trim()
                : "未知 Vulkan 初始化错误";
        if (act.diagnostics.reserveFatal()) {
            try {
                act.runOnUiThread(() -> act.showFatalGraphicsError(safeReason));
            } catch (RuntimeException rejected) {
                act.diagnostics.close();
            }
        }
        if (android.os.Looper.myLooper() != android.os.Looper.getMainLooper()) {
            try {
                act.diagnostics.awaitExit();
            } catch (InterruptedException ignored) {
                Thread.currentThread().interrupt();
            }
        }
    }

    private void showFatalGraphicsError(String safeReason) {
        try {
            if (ACTIVE_ACTIVITY_REF.get() != this || isFinishing() || isDestroyed()) {
                diagnostics.close();
                return;
            }
            preemptDiagnosticUi();
            String message = "当前设备无法初始化 Vulkan 图形渲染后端，可能是 GPU 驱动不满足所需 Vulkan 特性或系统图形接口异常。\n\n"
                    + "错误摘要：\n" + safeReason + "\n\n"
                    + "您可以点击下方按钮导出诊断日志发送给开发者，以便进一步适配。";
            final AlertDialog dlg = new AlertDialog.Builder(this)
                    .setTitle("图形初始化失败（Vulkan）")
                    .setMessage(message)
                    .setCancelable(false)
                    .setPositiveButton("导出 / 分享诊断日志", null)
                    .setNegativeButton("退出应用", (d, which) -> {
                        if (!diagnostics.owns((AlertDialog) d)) return;
                        dismissAndReleaseFatalGraphicsWait();
                        finishAffinity();
                        System.exit(1);
                    })
                    .create();
            dlg.setOnDismissListener(d -> {
                if (diagnostics.owns(dlg)) diagnostics.close();
            });
            dlg.setOnShowListener(d -> {
                Button exportBtn = dlg.getButton(AlertDialog.BUTTON_POSITIVE);
                if (exportBtn != null) {
                    exportBtn.setOnClickListener(v -> {
                        if (!requestDiagnosticLog(true, dlg)) {
                            Toast.makeText(this, "正在生成诊断日志，请稍候…", Toast.LENGTH_SHORT).show();
                        }
                    });
                }
            });
            if (diagnostics.bind(dlg)) dlg.show();
        } catch (RuntimeException ignored) {
            dismissAndReleaseFatalGraphicsWait();
        }
    }

    private boolean hasBundledAssetsPak() {
        return hasBundledAssetsPak(getApplicationContext());
    }

    private static boolean hasBundledAssetsPak(Context appCtx) {
        try (AssetFileDescriptor afd = appCtx.getAssets().openFd(PatchImportManager.ASSETS_PAK_FILENAME)) {
            return afd != null && afd.getLength() > 0L;
        } catch (IOException | RuntimeException e) {
            return false;
        }
    }

    private static long getBundledCodePakAssetLength(Context appCtx) {
        try (AssetFileDescriptor afd = appCtx.getAssets().openFd(PatchImportManager.CODE_PAK_FILENAME)) {
            if (afd != null && afd.getLength() > 0L) {
                return afd.getLength();
            }
        } catch (IOException | RuntimeException ignored) {
            // Fall through to stream probe in case APK packaging compressed the asset.
        }
        try (InputStream is = appCtx.getAssets().open(PatchImportManager.CODE_PAK_FILENAME)) {
            return is != null ? -1L : 0L;
        } catch (IOException | RuntimeException ignored) {
            return 0L;
        }
    }

    private boolean hasBundledCodePak() {
        return getBundledCodePakAssetLength(getApplicationContext()) != 0L;
    }

    private static void clearBundledCodePakEnv() {
        BUNDLED_CODE_PAK_SHA256 = null;
        BUNDLED_CODE_PAK_READY = false;
        try {
            Os.unsetenv("TE4_BUNDLED_CODE_PAK_PATH");
        } catch (ErrnoException | RuntimeException ignored) {
        }
    }

    private static boolean syncBundledCodePakEnvIfPresent(Context appCtx, long assetLen) {
        if (assetLen == 0L) {
            clearBundledCodePakEnv();
            return false;
        }
        String expectedStamp = "v1:" + BuildConfig.VERSION_CODE + ":" + getApkLastUpdateTime(appCtx) + ":" + assetLen;
        try {
            PatchImportManager.CodePakSyncResult sync = PatchImportManager.syncBundledCodePak(
                    appCtx.getFilesDir(),
                    expectedStamp,
                    () -> appCtx.getAssets().open(PatchImportManager.CODE_PAK_FILENAME));
            Os.setenv("TE4_BUNDLED_CODE_PAK_PATH", sync.canonicalPath, true);
            if (!sync.canonicalPath.equals(Os.getenv("TE4_BUNDLED_CODE_PAK_PATH"))) {
                clearBundledCodePakEnv();
                return false;
            }
            BUNDLED_CODE_PAK_SHA256 = sync.sha256;
            BUNDLED_CODE_PAK_READY = true;
            return true;
        } catch (ErrnoException | IOException | RuntimeException e) {
            android.util.Log.w("TE4Activity", "Failed to sync bundled te4-code.pak", e);
            clearBundledCodePakEnv();
            return false;
        }
    }

    private void showBlockingCodePakFailedDialog() {
        if (isFinishing() || isDestroyed()) {
            return;
        }
        if (startupGateDialog != null && startupGateDialog.isShowing()) {
            try {
                startupGateDialog.dismiss();
            } catch (Throwable ignored) {
            }
        }
        String msg = "客户端内置脚本包（te4-code.pak）初始化失败，通常是由于设备内部存储空间不足或文件系统写入异常。\n\n"
                + "请释放至少 32 MB 内部存储空间后点击「重试」，或退出应用后重新打开。";
        startupGateDialog = new AlertDialog.Builder(this)
                .setTitle("内置脚本包初始化失败")
                .setMessage(msg)
                .setCancelable(false)
                .setPositiveButton("重试", (d, which) -> {
                    if (startupGateDialog != d || !currentStartup()
                            || startupActivationState != StartupActivationState.CODE_FAILED) return;
                    startupGateReason = StartupGateReason.PATCH_ACTIVATION;
                    enqueueAssetCheck(true);
                })
                .setNegativeButton("退出应用", (d, which) -> {
                    finishAffinity();
                    System.exit(1);
                })
                .create();
        try {
            startupGateDialog.show();
        } catch (RuntimeException ignored) {
            startupGateDialog = null;
            finish();
        }
    }

    private static long getApkLastUpdateTime(Context ctx) {
        try {
            PackageInfo pi = ctx.getPackageManager().getPackageInfo(ctx.getPackageName(), 0);
            return pi != null ? pi.lastUpdateTime : 0L;
        } catch (Exception e) {
            return 0L;
        }
    }

    private static String computeCurrentBaseFingerprint(Context appCtx, boolean bundled, File externalAssetFile) {
        File pakFile = (externalAssetFile != null
                && PatchImportManager.ASSETS_PAK_FILENAME.equals(externalAssetFile.getName()))
                ? externalAssetFile
                : null;
        return PatchImportManager.computeBaseFingerprint(
                bundled,
                BuildConfig.VERSION_CODE,
                BuildConfig.VERSION_NAME,
                getApkLastUpdateTime(appCtx),
                pakFile,
                BUNDLED_CODE_PAK_SHA256);
    }

    private static String describeBaseSource(Context appCtx, boolean bundled, File usable) {
        if (bundled) return "APK 内置";
        File filesDir = appCtx.getFilesDir();
        if (usable == null) {
            return "未检测到有效资源包";
        }
        if (PatchImportManager.ASSETS_PAK_FILENAME.equals(usable.getName())) {
            File parent = usable.getParentFile();
            if (parent != null && parent.equals(filesDir)) {
                return "内部存储 te4-assets.pak";
            }
            return "外部存储 te4-assets.pak";
        }
        return "本地松散资源目录";
    }

    private static void clearActivePatchEnv() {
        ACTIVE_PATCH_BOOT_TOKEN = null;
        try {
            Os.unsetenv("TE4_ACTIVE_PATCH_PATH");
        } catch (ErrnoException | RuntimeException ignored) {
        }
    }

    private static boolean publishStartupPatchEnv(PatchImportManager.StartupPatchResult res) {
        try {
            if (res != null
                    && res.state == PatchImportManager.StartupState.ACTIVE
                    && res.activePatchPath != null
                    && !res.activePatchPath.isEmpty()) {
                Os.setenv("TE4_ACTIVE_PATCH_PATH", res.activePatchPath, true);
                ACTIVE_PATCH_BOOT_TOKEN = res.bootToken;
            } else {
                clearActivePatchEnv();
            }
            return true;
        } catch (ErrnoException | RuntimeException e) {
            android.util.Log.w("TE4Activity", "Failed to update TE4_ACTIVE_PATCH_PATH env", e);
            clearActivePatchEnv();
            return false;
        }
    }

    // Activation state belongs to the main looper. Workers retain only the application context.
    private void runAsyncStartupPatchActivation() {
        if (startupActivationState == StartupActivationState.NOT_STARTED) enqueueAssetCheck(false);
        else if (startupActivationState == StartupActivationState.IN_PROGRESS) scheduleAssetProgress();
        else finishPatchActivationOnUi();
    }

    private void scheduleAssetProgress() {
        if (startupProgress == null && !progressScheduled) {
            progressScheduled = true;
            MAIN.postDelayed(showStartupProgress, 250);
        }
    }

    private void enqueueAssetCheck(boolean retryCode) {
        startupActivationState = StartupActivationState.IN_PROGRESS;
        scheduleAssetProgress();
        Context app = getApplicationContext();
        try {
            SAVE_IMPORT_EXECUTOR.execute(() -> {
                DiagnosticLogManager.capturePreviousRun(app);
                StartupActivationState result = prepareStartupAssets(app, retryCode);
                MAIN.post(() -> {
                    startupActivationState = result;
                    postStartupState();
                });
            });
        } catch (RuntimeException rejected) {
            startupActivationState = StartupActivationState.CODE_FAILED;
            postStartupState();
        }
    }

    private static StartupActivationState prepareStartupAssets(Context app, boolean retryCode) {
        boolean bundled;
        File external;
        clearActivePatchEnv();
        try {
            long length = getBundledCodePakAssetLength(app);
            if (!syncBundledCodePakEnvIfPresent(app, length) && (length != 0 || retryCode)) {
                return StartupActivationState.CODE_FAILED;
            }
            if (retryCode) return StartupActivationState.CODE_RESTART;
            bundled = hasBundledAssetsPak(app);
            external = bundled ? null : PatchImportManager.findUsableExternalBaseAssets(
                    app.getFilesDir(), app.getExternalFilesDir(null));
            if (!bundled && external == null) return StartupActivationState.BASE_MISSING;
        } catch (RuntimeException e) {
            android.util.Log.w("TE4Activity", "Startup asset check failed", e);
            return StartupActivationState.CODE_FAILED;
        }
        String base = bundled ? "APK 内置" : "本地资源包";
        try {
            base = describeBaseSource(app, bundled, external);
            String fingerprint = computeCurrentBaseFingerprint(app, bundled, external);
            PatchImportManager.StartupPatchResult result = PatchImportManager.prepareStartupPatch(
                    app.getFilesDir(), BuildConfig.NATIVE_ABI_VERSION, fingerprint);
            if (publishStartupPatchEnv(result)) {
                startupFeedback = new PatchFeedback(result, base);
                return StartupActivationState.READY;
            }
        } catch (Throwable e) {
            android.util.Log.w("TE4Activity", "Startup patch activation failed", e);
        }
        clearActivePatchEnv();
        startupFeedback = new PatchFeedback(null, base);
        return StartupActivationState.FAILED;
    }

    private void finishPatchActivationOnUi() {
        if (!currentStartup() || startupGateReason != StartupGateReason.PATCH_ACTIVATION
                || !SAVE_STARTUP.state().permitsAssets()) return;
        clearStartupProgress();
        switch (startupActivationState) {
            case CODE_FAILED:
                startupGateReason = StartupGateReason.CODE_PAK_FAILED;
                showBlockingCodePakFailedDialog();
                return;
            case CODE_RESTART:
                startupGateReason = StartupGateReason.CODE_PAK_FAILED;
                if (!restartApplicationCleanly()) {
                    showManualRestartGuidanceDialog("内置脚本包已就绪，但无法自动重启。请手动关闭并重新打开应用。");
                }
                return;
            case BASE_INSTALLED:
            case BASE_RESTART_REQUIRED:
            case BASE_MISSING:
                startupGateReason = StartupGateReason.MISSING_BASE_ASSETS;
                if (startupActivationState == StartupActivationState.BASE_MISSING) {
                    presentBlockingFirstRunAssetsDialogOrFail(false);
                }
                if (currentStartup()) resumeBaseSelection();
                return;
            case READY:
            case FAILED: // Existing fallback to the base game with the patch disabled.
                break;
            default:
                return;
        }
        surfaceReleased = true;
        startupGateReason = StartupGateReason.NONE;
        startupGateBlocking = false;
        mSurface.setVisibility(View.VISIBLE);
        mSurface.requestFocus();
        startupNoticesPending = true;
        renderSavePage();
    }

    // A restored save flow owns the window until its last page closes.
    private void presentStartupNotices() {
        if (!diagnostics.normal() || !saveUiResumed || startupGateBlocking || ACTIVE_ACTIVITY_REF.get() != this
                || isFinishing() || isDestroyed() || SAVE_FLOW.page() != null) return;
        startupNoticesPending = false;
        maybeShowStartupPatchNotice();
        if (patchNoticeDialog != null && patchNoticeDialog.isShowing()) {
            patchNoticeDialog.setOnDismissListener(d -> {
                if (ACTIVE_ACTIVITY_REF.get() == this && !isFinishing() && !isDestroyed()) finishStartupNotices();
            });
        } else {
            finishStartupNotices();
        }
    }

    private void finishStartupNotices() {
        if (!diagnostics.normal()) return;
        resumeStartupSelection();
        schedulePendingCrashCheck();
        renderPatchBanner();
    }

    private void resumeStartupSelection() {
        if (startupSelection == null || (!surfaceReleased && !startupSelectionIsBase)) return;
        Uri uri = startupSelection;
        startupSelection = null;
        long token = tryAcquirePatchToken();
        if (token == 0) {
            Toast.makeText(this, "当前有任务正在运行，请稍后重新选择文件。", Toast.LENGTH_LONG).show();
        } else if (startupSelectionIsBase) {
            pendingAssetsPickerToken = token;
            handleAssetsPakPickerResult(RESULT_OK, new Intent().setData(uri));
        } else {
            pendingPatchPickerToken = token;
            handlePatchPickerResult(RESULT_OK, new Intent().setData(uri));
        }
    }

    private void resumeBaseSelection() {
        if (startupActivationState.needsBaseRestart()) {
            dismissPatchProgressDialog();
            if (startupGateDialog != null) {
                startupGateDialog.dismiss();
                startupGateDialog = null;
            }
            if (patchResultDialog != null && patchResultDialog.isShowing()) return;
            // Consume the automatic attempt before launching another Activity.
            boolean automatic = startupActivationState == StartupActivationState.BASE_INSTALLED;
            startupActivationState = startupActivationState.afterRestartAttempt();
            if (automatic && restartApplicationCleanly()) return;
            showManualRestartGuidanceDialog("基础资源包已安装，请重试重启，或退出后手动重新打开应用。");
            if (patchResultDialog == null) finish();
        } else if (startupBaseResult != null) {
            PatchImportManager.ImportResult result = startupBaseResult;
            startupBaseResult = null;
            showPatchImportResultDialog(result, true, startupBaseName);
            startupBaseName = null;
        } else if (assetsImportCancelFlag != null && patchProgressDialog == null) {
            showAssetsPakProgressDialog("正在导入基础资源包…", assetsImportCancelFlag);
        } else {
            resumeStartupSelection();
        }
    }

    private void releaseBaseAssetsMissingWait() {
        CountDownLatch latch;
        synchronized (baseAssetsMissingLock) {
            latch = baseAssetsMissingLatch;
            baseAssetsMissingLatch = null;
        }
        if (latch != null) {
            latch.countDown();
        }
    }

    private void schedulePatchReflow() {
        MAIN.removeCallbacks(reflowPatchBanner);
        MAIN.post(reflowPatchBanner);
    }

    private void clearPatchBanner() {
        MAIN.removeCallbacks(reflowPatchBanner);
        MAIN.removeCallbacks(hidePatchBanner);
        if (patchBanner != null && patchBanner.getParent() instanceof android.view.ViewGroup) {
            android.view.ViewGroup parent = (android.view.ViewGroup) patchBanner.getParent();
            parent.removeOnLayoutChangeListener(patchBoundsChanged);
            parent.removeView(patchBanner);
        }
        patchBanner = null;
    }

    private void renderPatchBanner() {
        PatchFeedback feedback = startupFeedback;
        if (!diagnostics.normal() || feedback == null || mLayout == null || ACTIVE_ACTIVITY_REF.get() != this || mSingleton != this
                || !surfaceReleased || startupGateBlocking || isFinishing() || isDestroyed()) return;
        String message = feedback.takeBanner(saveUiResumed && hasWindowFocus() && !startupNoticesPending
                && !checkingStartupCrash
                && pendingStartupCrash == null && SAVE_FLOW.page() == null
                && (exportChooserDialog == null || !exportChooserDialog.isShowing())
                && (crashPromptDialog == null || !crashPromptDialog.isShowing())
                && (patchManagerDialog == null || !patchManagerDialog.isShowing())
                && (patchProgressDialog == null || !patchProgressDialog.isShowing())
                && (patchResultDialog == null || !patchResultDialog.isShowing()));
        if (message == null) return;
        // SDL's RelativeLayout dispatches through this non-interactive child to the surface.
        if (patchBanner == null) {
            patchBanner = new TextView(this);
            patchBanner.setTextColor(0xffffffff);
            patchBanner.setBackgroundColor(0xeb18222e);
            patchBanner.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
            android.widget.RelativeLayout.LayoutParams params = new android.widget.RelativeLayout.LayoutParams(-2, -2);
            params.addRule(android.widget.RelativeLayout.CENTER_HORIZONTAL);
            mLayout.addView(patchBanner, params);
            mLayout.addOnLayoutChangeListener(patchBoundsChanged);
        }
        MAIN.removeCallbacks(reflowPatchBanner);
        patchBanner.setContentDescription(message);
        fitPatchBanner();
        MAIN.removeCallbacks(hidePatchBanner);
        MAIN.postDelayed(hidePatchBanner, 6500);
    }

    private void fitPatchBanner() {
        if (patchBanner == null || mLayout == null || patchBanner.getParent() != mLayout
                || ACTIVE_ACTIVITY_REF.get() != this || startupFeedback == null) return;
        int[] inset = cachedCutoutInsets;
        int pad = Math.round(8 * getResources().getDisplayMetrics().density);
        // The banner stays centered, so reserve the larger cutout on both sides.
        int width = mLayout.getWidth() - 2 * (Math.max(inset[0], inset[2]) + pad);
        int height = (mLayout.getHeight() - inset[1] - inset[3]) / 2 - pad;
        if (width <= 2 * pad || height <= 2 * pad) {
            patchBanner.setVisibility(View.INVISIBLE);
            return;
        }
        android.widget.RelativeLayout.LayoutParams params =
                (android.widget.RelativeLayout.LayoutParams) patchBanner.getLayoutParams();
        params.topMargin = inset[1] + pad;
        patchBanner.setLayoutParams(params);
        patchBanner.setPadding(pad, pad, pad, pad);
        patchBanner.setTextSize(15);
        patchBanner.setMaxWidth(width);
        patchBanner.setMaxHeight(height);

        // Measure off hierarchy with the same TextView defaults, font scale and wrapping.
        // Never publish trial strings to the live accessibility region.
        TextView probe = new TextView(this);
        probe.setTextSize(15);
        probe.setPadding(pad, pad, pad, pad);
        int widthSpec = View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.AT_MOST);
        String text = startupFeedback.bannerText(candidate -> {
            probe.setText(candidate);
            probe.measure(widthSpec, View.MeasureSpec.UNSPECIFIED);
            return probe.getMeasuredHeight() <= height;
        });
        patchBanner.setVisibility(text == null ? View.INVISIBLE : View.VISIBLE);
        if (text != null && !text.contentEquals(patchBanner.getText())) patchBanner.setText(text);
    }

    public boolean confirmPatchBootFromNative(String stage) {
        Context appCtx = getApplicationContext();
        PatchFeedback feedback = startupFeedback;
        String bootToken = ACTIVE_PATCH_BOOT_TOKEN;
        if (appCtx == null || feedback == null || feedback.active == null || bootToken == null
                || !bootToken.equals(feedback.active.activeBootToken) || ACTIVE_ACTIVITY_REF.get() != this) return false;
        PatchImportManager.PatchMetadata receipt =
                PatchImportManager.confirmPatchBootReceipt(appCtx.getFilesDir(), bootToken, stage);
        if (receipt == null) return false;
        if (feedback.active.verified) return true;
        MAIN.post(() -> {
            if (feedback != startupFeedback || !feedback.accept(receipt)) return;
            TE4Activity target = ACTIVE_ACTIVITY_REF.get();
            if (target == null || target.isFinishing() || target.isDestroyed()) return;
            if (target.patchManagerDialog != null && target.patchManagerDialog.isShowing()
                    && target.patchSummary != null) target.patchSummary.setText(feedback.current());
            target.renderPatchBanner();
        });
        return true;
    }

    public boolean openPatchManagerFromNative() {
        if (isFinishing() || isDestroyed()) {
            return false;
        }
        try {
            runOnUiThread(this::showPatchManagerDialog);
            return true;
        } catch (RuntimeException e) {
            return false;
        }
    }

    public void onNativeBaseAssetsMissingFromNative() {
        if (isFinishing() || isDestroyed()) {
            return;
        }
        final CountDownLatch latch = new CountDownLatch(1);
        synchronized (baseAssetsMissingLock) {
            if (baseAssetsMissingLatch != null) {
                baseAssetsMissingLatch.countDown();
            }
            baseAssetsMissingLatch = latch;
        }
        try {
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) {
                    releaseBaseAssetsMissingWait();
                    return;
                }
                startupGateBlocking = true;
                startupGateReason = StartupGateReason.MISSING_BASE_ASSETS;
                if (mSurface != null) {
                    mSurface.setVisibility(View.GONE);
                }
                presentBlockingFirstRunAssetsDialogOrFail(true);
            });
        } catch (RuntimeException e) {
            releaseBaseAssetsMissingWait();
            return;
        }
        if (android.os.Looper.myLooper() != android.os.Looper.getMainLooper()) {
            try {
                latch.await();
            } catch (InterruptedException ignored) {
                Thread.currentThread().interrupt();
            }
        }
    }

    private void presentBlockingFirstRunAssetsDialogOrFail(boolean releaseNativeLatch) {
        boolean shown = false;
        try {
            shown = showBlockingFirstRunAssetsDialog();
        } catch (Throwable t) {
            android.util.Log.w("TE4Activity", "Failed to show first-run assets dialog", t);
            startupGateDialog = null;
        }
        if (!shown) {
            if (releaseNativeLatch) {
                releaseBaseAssetsMissingWait();
            }
            try {
                Toast.makeText(this, "无法显示基础资源包导入界面，请重试或重新打开应用", Toast.LENGTH_LONG).show();
            } catch (Throwable ignored) {
            }
            finish();
        }
    }

    private boolean showBlockingFirstRunAssetsDialog() {
        if (isFinishing() || isDestroyed()) return false;
        if (startupGateDialog != null && startupGateDialog.isShowing()) {
            try { startupGateDialog.dismiss(); } catch (Throwable ignored) {}
        }
        String msg = "当前安装的是轻量化客户端（Thin APK），尚未检测到有效的基础资源包（te4-assets.pak）。\n\n"
                + "请点击下方按钮从设备存储选择并导入 te4-assets.pak（约 480 MB，兼容旧版 530 MB 完整包，仅需导入一次；后续更新只需安装新版轻量化客户端或热更补丁）。";
        startupGateDialog = new AlertDialog.Builder(this)
                .setTitle("首次运行需要导入基础资源包")
                .setMessage(msg)
                .setCancelable(false)
                .setPositiveButton("导入基础资源包 (te4-assets.pak)", null)
                .setNegativeButton("退出应用", (d, which) -> {
                    releaseBaseAssetsMissingWait();
                    finishAffinity();
                    System.exit(0);
                })
                .create();
        startupGateDialog.setOnShowListener(dialogInterface -> {
            Button importBtn = startupGateDialog.getButton(AlertDialog.BUTTON_POSITIVE);
            if (importBtn != null) {
                importBtn.setOnClickListener(v -> launchAssetsPakPicker());
            }
        });
        try {
            startupGateDialog.show();
            return true;
        } catch (RuntimeException ignored) {
            startupGateDialog = null;
            return false;
        }
    }

    private void maybeShowStartupPatchNotice() {
        PatchFeedback feedback = startupFeedback;
        if (feedback == null || feedback.disabled.isEmpty() || isFinishing() || isDestroyed()) return;
        patchNoticeDialog = new AlertDialog.Builder(this)
                .setTitle("热更补丁未启用")
                .setMessage(feedback.disabled)
                .setPositiveButton("知道了", null)
                .create();
        try {
            patchNoticeDialog.show();
        } catch (RuntimeException ignored) {
            patchNoticeDialog = null;
        }
    }

    private void dismissPatchResultDialog() {
        if (patchResultDialog != null) {
            try { patchResultDialog.dismiss(); } catch (Throwable ignored) {}
            patchResultDialog = null;
        }
    }

    private void showManualRestartGuidanceDialog(String msg) {
        if (isFinishing() || isDestroyed()) return;
        dismissPatchResultDialog();
        patchResultDialog = new AlertDialog.Builder(this)
                .setTitle("需要重启应用生效")
                .setMessage(msg)
                .setCancelable(false)
                .setPositiveButton("重试重启", (d, w) -> {
                    if (d != patchResultDialog || ACTIVE_ACTIVITY_REF.get() != this) return;
                    if (!restartApplicationCleanly()) {
                        showManualRestartGuidanceDialog(msg);
                    }
                })
                .setNegativeButton("退出应用", (d, w) -> {
                    if (d != patchResultDialog || ACTIVE_ACTIVITY_REF.get() != this) return;
                    finishAffinity();
                    System.exit(0);
                })
                .create();
        try {
            patchResultDialog.show();
        } catch (RuntimeException ignored) {
            patchResultDialog = null;
        }
    }

    private void showPatchManagerDialog() {
        PatchFeedback feedback = startupFeedback;
        if (!diagnostics.normal() || feedback == null || !surfaceReleased || startupGateBlocking || !saveUiResumed
                || startupNoticesPending || SAVE_FLOW.page() != null
                || (patchNoticeDialog != null && patchNoticeDialog.isShowing())
                || (crashPromptDialog != null && crashPromptDialog.isShowing())
                || ACTIVE_ACTIVITY_REF.get() != this || isFinishing() || isDestroyed()) return;
        clearPatchBanner();
        dismissPatchManagerDialog();
        Context appCtx = getApplicationContext();
        PatchImportManager.PatchState state;
        boolean hasCorruptState;
        synchronized (PATCH_STATE_LOCK) {
            state = PatchImportManager.getPatchState(appCtx.getFilesDir());
            hasCorruptState = PatchImportManager.hasCorruptPatchState(appCtx.getFilesDir());
        }
        PatchImportManager.PatchMetadata active = state != null ? state.active : null;
        PatchImportManager.PendingAction pending = state != null ? state.pending : null;
        boolean bundled = hasBundledAssetsPak();

        StringBuilder sb = new StringBuilder();
        sb.append("客户端版本：").append(BuildConfig.VERSION_NAME)
                .append("（ABI v").append(BuildConfig.NATIVE_ABI_VERSION).append("）\n");
        sb.append("本次启动的基础资源包：").append(feedback.base).append('\n');
        if (baseReplacementPending) sb.append("新基础资源包已安装，重启后生效。\n");
        if (BUNDLED_CODE_PAK_READY) {
            sb.append("内置脚本包：te4-code.pak（已启用）\n");
        } else if (hasBundledCodePak()) {
            sb.append("内置脚本包：te4-code.pak（未就绪，请清理空间后重启）\n");
        }
        StringBuilder details = new StringBuilder();
        if (feedback.active != null && !feedback.active.description.isEmpty()) {
            details.append("补丁说明：").append(feedback.active.description).append('\n');
        }
        if (pending != null) details.append(PatchFeedback.pending(pending)).append('\n');
        if (hasCorruptState) {
            details.append("异常提示：检测到已隔离的损坏补丁状态文件（state.corrupt.json），可点击下方按钮清理。\n");
        }

        ScrollView scrollView = new ScrollView(this);
        LinearLayout container = new LinearLayout(this);
        container.setOrientation(LinearLayout.VERTICAL);
        int pad = (int) (20 * getResources().getDisplayMetrics().density);
        container.setPadding(pad, pad / 2, pad, pad / 2);

        TextView infoView = new TextView(this);
        infoView.setText(sb.toString().trim());
        container.addView(infoView);
        patchSummary = new TextView(this);
        patchSummary.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        patchSummary.setText(feedback.current());
        container.addView(patchSummary);
        if (details.length() > 0) {
            TextView extra = new TextView(this);
            extra.setText(details.toString().trim());
            container.addView(extra);
        }

        if (pending != null || baseReplacementPending) {
            Button btnRestartNow = new Button(this);
            btnRestartNow.setText("立即重启生效");
            btnRestartNow.setOnClickListener(v -> {
                dismissPatchManagerDialog();
                if (!restartApplicationCleanly()) {
                    showManualRestartGuidanceDialog("资源或补丁变更已就绪，但无法自动重启。请手动关闭并重新打开应用以生效。");
                }
            });
            container.addView(btnRestartNow);
        }

        Button btnImportPatch = new Button(this);
        btnImportPatch.setText("导入热更补丁 (.teap)");
        btnImportPatch.setOnClickListener(v -> {
            dismissPatchManagerDialog();
            launchPatchPicker();
        });
        container.addView(btnImportPatch);

        boolean canRollback = active != null || (pending != null && "install".equals(pending.action));
        if (canRollback) {
            Button btnRollback = new Button(this);
            btnRollback.setText("回滚 / 清除补丁");
            btnRollback.setOnClickListener(v -> {
                dismissPatchManagerDialog();
                confirmAndRunPatchRollback();
            });
            container.addView(btnRollback);
        }

        if (hasCorruptState) {
            Button btnClearCorrupt = new Button(this);
            btnClearCorrupt.setText("清除损坏的补丁状态");
            btnClearCorrupt.setOnClickListener(v -> {
                dismissPatchManagerDialog();
                runClearCorruptPatchState();
            });
            container.addView(btnClearCorrupt);
        }

        if (!bundled) {
            Button btnImportAssets = new Button(this);
            btnImportAssets.setText("导入 / 更新基础资源包 (te4-assets.pak)");
            btnImportAssets.setOnClickListener(v -> {
                dismissPatchManagerDialog();
                launchAssetsPakPicker();
            });
            container.addView(btnImportAssets);
        }

        scrollView.addView(container);

        patchManagerDialog = new AlertDialog.Builder(this)
                .setTitle("热更补丁 / 资源包管理")
                .setView(scrollView)
                .setNegativeButton("关闭", null)
                .create();
        try {
            patchManagerDialog.show();
        } catch (RuntimeException ignored) {
            patchManagerDialog = null;
        }
    }

    private void dismissPatchManagerDialog() {
        if (patchManagerDialog != null) {
            try { patchManagerDialog.dismiss(); } catch (Throwable ignored) {}
            patchManagerDialog = null;
        }
    }

    private long tryAcquirePatchToken() {
        if (SAVE_IMPORT_ACTIVE_TOKEN.get() != 0L || ADDON_IMPORT_ACTIVE_TOKEN.get() != 0L) {
            return 0L;
        }
        final long token = PATCH_IMPORT_NEXT_TOKEN.getAndIncrement();
        if (!PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(0L, token)) {
            return 0L;
        }
        if (SAVE_IMPORT_ACTIVE_TOKEN.get() != 0L || ADDON_IMPORT_ACTIVE_TOKEN.get() != 0L) {
            PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
            return 0L;
        }
        return token;
    }

    @SuppressWarnings("deprecation")
    private void launchPatchPicker() {
        if (isFinishing() || isDestroyed()) return;
        final long token = tryAcquirePatchToken();
        if (token == 0L) {
            Toast.makeText(this, "当前已有存档、插件或补丁任务正在进行，请稍候。", Toast.LENGTH_SHORT).show();
            return;
        }
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        pendingPatchPickerToken = token;
        try {
            startActivityForResult(intent, REQ_IMPORT_PATCH);
        } catch (RuntimeException e) {
            pendingPatchPickerToken = 0L;
            PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
            Toast.makeText(this, "无法打开文件选择器", Toast.LENGTH_SHORT).show();
        }
    }

    @SuppressWarnings("deprecation")
    private void launchAssetsPakPicker() {
        if (isFinishing() || isDestroyed() || ACTIVE_ACTIVITY_REF.get() != this
                || startupActivationState.needsBaseRestart()) return;
        final long token = tryAcquirePatchToken();
        if (token == 0L) {
            Toast.makeText(this, "当前已有存档、插件或补丁任务正在进行，请稍候。", Toast.LENGTH_SHORT).show();
            return;
        }
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        pendingAssetsPickerToken = token;
        try {
            startActivityForResult(intent, REQ_IMPORT_ASSETS_PAK);
        } catch (RuntimeException e) {
            pendingAssetsPickerToken = 0L;
            PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
            Toast.makeText(this, "无法打开文件选择器", Toast.LENGTH_SHORT).show();
        }
    }

    private void confirmAndRunPatchRollback() {
        if (isFinishing() || isDestroyed()) return;
        dismissPatchResultDialog();
        patchResultDialog = new AlertDialog.Builder(this)
                .setTitle("确认回滚 / 清除热更补丁")
                .setMessage("确定要清除当前活动或待生效的热更补丁并恢复为基础资源包版本吗？（重启后生效）")
                .setPositiveButton("确认清除", (d, w) -> runPatchRollback())
                .setNegativeButton("取消", null)
                .create();
        try {
            patchResultDialog.show();
        } catch (RuntimeException ignored) {
            patchResultDialog = null;
        }
    }

    private void runClearCorruptPatchState() {
        final long token = tryAcquirePatchToken();
        if (token == 0L) {
            Toast.makeText(this, "当前已有存档、插件或补丁任务正在进行，请稍候。", Toast.LENGTH_SHORT).show();
            return;
        }
        final Context appCtx = getApplicationContext();
        try {
            SAVE_IMPORT_EXECUTOR.execute(() -> {
                boolean cleared;
                try {
                    synchronized (PATCH_STATE_LOCK) {
                        cleared = PatchImportManager.clearCorruptPatchState(appCtx.getFilesDir());
                    }
                } finally {
                    PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
                }
                final boolean finalCleared = cleared;
                final TE4Activity target = ACTIVE_ACTIVITY_REF.get();
                if (target != null && !target.isFinishing() && !target.isDestroyed()) {
                    target.runOnUiThread(() -> Toast.makeText(
                            target,
                            finalCleared ? "已清理损坏的补丁状态文件" : "未发现需要清理的损坏补丁状态",
                            Toast.LENGTH_SHORT).show());
                }
            });
        } catch (RuntimeException e) {
            PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
        }
    }

    private void runPatchRollback() {
        final long token = tryAcquirePatchToken();
        if (token == 0L) {
            Toast.makeText(this, "当前已有存档、插件或补丁任务正在进行，请稍候。", Toast.LENGTH_SHORT).show();
            return;
        }
        final Context appCtx = getApplicationContext();
        try {
            SAVE_IMPORT_EXECUTOR.execute(() -> {
                boolean staged;
                try {
                    synchronized (PATCH_STATE_LOCK) {
                        staged = PatchImportManager.stageRollbackPatch(appCtx.getFilesDir());
                    }
                } finally {
                    PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
                }
                final boolean finalStaged = staged;
                final TE4Activity target = ACTIVE_ACTIVITY_REF.get();
                if (target != null && !target.isFinishing() && !target.isDestroyed()) {
                    target.runOnUiThread(() -> {
                        if (target.isFinishing() || target.isDestroyed()) return;
                        target.dismissPatchResultDialog();
                        AlertDialog.Builder b = new AlertDialog.Builder(target)
                                .setTitle(finalStaged ? "已暂存清除热更补丁" : "未找到活动补丁")
                                .setMessage(finalStaged
                                        ? "已暂存清除热更补丁操作，重启游戏后将恢复为基础资源包版本。"
                                        : "当前没有可清除的热更补丁。");
                        if (finalStaged) {
                            b.setPositiveButton("立即重启生效", (d, w) -> {
                                if (!target.restartApplicationCleanly()) {
                                    target.showManualRestartGuidanceDialog("已暂存清除热更补丁，请手动关闭并重新打开应用以生效。");
                                }
                            }).setNegativeButton("稍后重启", null);
                        } else {
                            b.setPositiveButton("确定", null);
                        }
                        target.patchResultDialog = b.create();
                        try { target.patchResultDialog.show(); } catch (RuntimeException ignored) { target.patchResultDialog = null; }
                    });
                }
            });
        } catch (RuntimeException e) {
            PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
        }
    }

    private void handlePatchPickerResult(int resultCode, Intent data) {
        final long token = pendingPatchPickerToken;
        pendingPatchPickerToken = 0L;
        if (token == 0L || token != PATCH_IMPORT_ACTIVE_TOKEN.get()) {
            return;
        }
        if (resultCode != RESULT_OK || data == null || data.getData() == null) {
            PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
            return;
        }
        final Uri uri = data.getData();
        final Context appCtx = getApplicationContext();
        final boolean bundled = hasBundledAssetsPak();
        showPatchProgressDialog("正在校验并暂存热更补丁…");
        try {
            SAVE_IMPORT_EXECUTOR.execute(() -> {
                PatchImportManager.ImportResult res;
                try (InputStream is = appCtx.getContentResolver().openInputStream(uri)) {
                    if (is == null) {
                        res = new PatchImportManager.ImportResult(
                                PatchImportManager.Status.IO_ERROR, "无法读取所选补丁文件", null,
                                0, BuildConfig.NATIVE_ABI_VERSION, 0L);
                    } else {
                        String displayName = queryDisplayName(appCtx, uri);
                        File usableExt = bundled
                                ? null
                                : PatchImportManager.findUsableExternalBaseAssets(
                                        appCtx.getFilesDir(), appCtx.getExternalFilesDir(null));
                        String baseFp = computeCurrentBaseFingerprint(appCtx, bundled, usableExt);
                        // Streaming copy & ZIP/SHA-256 validation run without holding PATCH_STATE_LOCK.
                        res = PatchImportManager.importPatch(
                                appCtx.getFilesDir(), displayName, is, BuildConfig.NATIVE_ABI_VERSION, baseFp);
                    }
                } catch (Throwable t) {
                    res = new PatchImportManager.ImportResult(
                            PatchImportManager.Status.IO_ERROR, t.getMessage(), null,
                            0, BuildConfig.NATIVE_ABI_VERSION, 0L);
                } finally {
                    PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
                }
                final PatchImportManager.ImportResult finalRes = res;
                final TE4Activity target = ACTIVE_ACTIVITY_REF.get();
                if (target != null && !target.isFinishing() && !target.isDestroyed()) {
                    target.runOnUiThread(() -> target.showPatchImportResultDialog(finalRes, false, null));
                }
            });
        } catch (RuntimeException e) {
            dismissPatchProgressDialog();
            PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
        }
    }

    private void handleAssetsPakPickerResult(int resultCode, Intent data) {
        final long token = pendingAssetsPickerToken;
        pendingAssetsPickerToken = 0L;
        if (token == 0L || token != PATCH_IMPORT_ACTIVE_TOKEN.get()) {
            return;
        }
        if (resultCode != RESULT_OK || data == null || data.getData() == null) {
            PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
            return;
        }
        final Uri uri = data.getData();
        final Context appCtx = getApplicationContext();
        final boolean firstRun = !surfaceReleased;
        final boolean allowMediaOnly = BUNDLED_CODE_PAK_READY;
        final AtomicBoolean cancelFlag = new AtomicBoolean(false);
        assetsImportCancelFlag = cancelFlag;
        showAssetsPakProgressDialog("正在检查所选基础资源包…", cancelFlag);
        try {
            SAVE_IMPORT_EXECUTOR.execute(() -> {
                PatchImportManager.ImportResult res;
                String displayName = "unknown";
                try {
                    OpenableMeta meta = queryOpenableMeta(appCtx, uri);
                    displayName = meta.displayName;
                    long expectedSize = meta.sizeBytes;
                    String lowerName = displayName.toLowerCase(Locale.ROOT);
                    if (lowerName.endsWith(".teap")) {
                        res = new PatchImportManager.ImportResult(
                                PatchImportManager.Status.INVALID_ARCHIVE,
                                "您选择的是热更补丁文件（" + displayName + "），请在「热更补丁 / 资源包管理 → 导入热更补丁 (.teap)」中导入。",
                                null, 0, 0, 0L);
                    } else if (lowerName.endsWith(".teaa") || lowerName.endsWith(".teaac")) {
                        res = new PatchImportManager.ImportResult(
                                PatchImportManager.Status.INVALID_ARCHIVE,
                                "您选择的是插件 / DLC 文件（" + displayName + "），请在主菜单「插件 (Addons)」中导入。",
                                null, 0, 0, 0L);
                    } else if (lowerName.endsWith(".apk")) {
                        res = new PatchImportManager.ImportResult(
                                PatchImportManager.Status.INVALID_ARCHIVE,
                                "您选择的是客户端安装包（" + displayName + "），请选择基础资源包 te4-assets.pak。",
                                null, 0, 0, 0L);
                    } else if (expectedSize > 0L) {
                        long availBytes = -1L;
                        try {
                            StatFs stat = new StatFs(appCtx.getFilesDir().getAbsolutePath());
                            availBytes = stat.getAvailableBytes();
                        } catch (RuntimeException ignored) {
                        }
                        long neededBytes = expectedSize + ASSETS_IMPORT_FREE_SPACE_MARGIN_BYTES;
                        if (availBytes >= 0L && availBytes < neededBytes) {
                            long needMb = (neededBytes + (1024L * 1024L - 1L)) / (1024L * 1024L);
                            long availMb = availBytes / (1024L * 1024L);
                            res = new PatchImportManager.ImportResult(
                                    PatchImportManager.Status.LIMIT_EXCEEDED,
                                    "设备可用存储空间不足（需要至少 " + needMb + " MB，当前可用 " + availMb + " MB），请清理空间后重试。",
                                    null, 0, 0, 0L);
                        } else {
                            res = runAssetsPakStreamImport(appCtx, uri, expectedSize, allowMediaOnly, cancelFlag);
                        }
                    } else {
                        res = runAssetsPakStreamImport(appCtx, uri, expectedSize, allowMediaOnly, cancelFlag);
                    }
                } catch (Throwable t) {
                    res = new PatchImportManager.ImportResult(
                            PatchImportManager.Status.IO_ERROR, t.getMessage(), null, 0, 0, 0L);
                }
                final PatchImportManager.ImportResult finalRes = res;
                final String finalDisplayName = displayName;
                MAIN.post(() -> {
                    if (assetsImportCancelFlag != cancelFlag) return;
                    assetsImportCancelFlag = null;
                    PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
                    TE4Activity target = ACTIVE_ACTIVITY_REF.get();
                    if (!firstRun && finalRes != null && finalRes.status == PatchImportManager.Status.OK) {
                        baseReplacementPending = true;
                    }
                    if (firstRun) {
                        startupActivationState = startupActivationState.afterBaseImport(
                                finalRes != null && finalRes.status == PatchImportManager.Status.OK);
                        if (!startupActivationState.needsBaseRestart()) {
                            startupBaseResult = finalRes;
                            startupBaseName = finalDisplayName;
                        }
                        if (target != null) target.renderStartup();
                    } else if (target != null && !target.isFinishing() && !target.isDestroyed()) {
                        target.showPatchImportResultDialog(finalRes, true, finalDisplayName);
                    }
                });
            });
        } catch (RuntimeException e) {
            if (assetsImportCancelFlag == cancelFlag) {
                assetsImportCancelFlag = null;
            }
            dismissPatchProgressDialog();
            PATCH_IMPORT_ACTIVE_TOKEN.compareAndSet(token, 0L);
        }
    }

    private static PatchImportManager.ImportResult runAssetsPakStreamImport(
            Context appCtx,
            Uri uri,
            long expectedSize,
            boolean allowMediaOnly,
            AtomicBoolean cancelFlag) throws IOException {
        try (InputStream is = appCtx.getContentResolver().openInputStream(uri)) {
            if (is == null) {
                return new PatchImportManager.ImportResult(
                        PatchImportManager.Status.IO_ERROR, "无法读取所选资源包文件", null, 0, 0, 0L);
            }
            return PatchImportManager.importBaseAssetsPak(
                    appCtx.getFilesDir(),
                    is,
                    expectedSize,
                    allowMediaOnly,
                    cancelFlag,
                    new PatchImportManager.PakProgressListener() {
                        @Override
                        public void onCopyProgress(long bytesCopied, long totalExpected) {
                            final TE4Activity t = ACTIVE_ACTIVITY_REF.get();
                            if (t == null || t.isFinishing() || t.isDestroyed()) return;
                            final long mb = bytesCopied / (1024L * 1024L);
                            final int permille;
                            final String text;
                            if (totalExpected > 0L) {
                                long totalMb = Math.max(1L, totalExpected / (1024L * 1024L));
                                permille = (int) Math.max(0L, Math.min(1000L, (bytesCopied * 1000L) / totalExpected));
                                text = "阶段 1/2：正在复制基础资源包… " + mb + " / " + totalMb + " MB (" + (permille / 10) + "%)";
                            } else {
                                permille = -1;
                                text = "阶段 1/2：正在复制基础资源包… 已复制 " + mb + " MB";
                            }
                            t.runOnUiThread(() -> t.updateAssetsPakProgress(text, permille));
                        }

                        @Override
                        public void onVerifyProgress(long bytesVerified, long totalBytes) {
                            final TE4Activity t = ACTIVE_ACTIVITY_REF.get();
                            if (t == null || t.isFinishing() || t.isDestroyed()) return;
                            final long mb = bytesVerified / (1024L * 1024L);
                            final long totalMb = Math.max(1L, totalBytes / (1024L * 1024L));
                            final int permille = (totalBytes > 0L)
                                    ? (int) Math.max(0L, Math.min(1000L, (bytesVerified * 1000L) / totalBytes))
                                    : -1;
                            final String text = "阶段 2/2：正在校验文件完整性 (CRC-32)… "
                                    + mb + " / " + totalMb + " MB"
                                    + (permille >= 0 ? (" (" + (permille / 10) + "%)") : "");
                            t.runOnUiThread(() -> t.updateAssetsPakProgress(text, permille));
                        }
                    });
        }
    }

    private void showAssetsPakProgressDialog(String initialMsg, final AtomicBoolean cancelFlag) {
        if (isFinishing() || isDestroyed()) return;
        dismissPatchProgressDialog();
        int pad = (int) (20 * getResources().getDisplayMetrics().density);
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(pad, pad / 2, pad, pad / 2);

        TextView msgView = new TextView(this);
        msgView.setText(initialMsg);
        box.addView(msgView);

        ProgressBar bar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        bar.setMax(1000);
        bar.setIndeterminate(true);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.topMargin = (int) (12 * getResources().getDisplayMetrics().density);
        bar.setLayoutParams(lp);
        box.addView(bar);

        patchProgressMessageView = msgView;
        patchProgressBar = bar;
        patchProgressDialog = new AlertDialog.Builder(this)
                .setTitle("正在导入基础资源包")
                .setView(box)
                .setCancelable(false)
                .setNegativeButton("取消", null)
                .create();
        patchProgressDialog.setOnShowListener(dialogInterface -> {
            Button cancelBtn = patchProgressDialog != null
                    ? patchProgressDialog.getButton(AlertDialog.BUTTON_NEGATIVE) : null;
            if (cancelBtn != null) {
                cancelBtn.setOnClickListener(v -> {
                    v.setEnabled(false);
                    if (cancelFlag != null) {
                        cancelFlag.set(true);
                    }
                    updateAssetsPakProgress("正在取消并清理临时文件…", -1);
                });
            }
        });
        try {
            patchProgressDialog.show();
        } catch (RuntimeException ignored) {
            patchProgressDialog = null;
            patchProgressMessageView = null;
            patchProgressBar = null;
        }
    }

    private void updateAssetsPakProgress(String msg, int permille) {
        if (patchProgressDialog == null || !patchProgressDialog.isShowing()) return;
        try {
            if (patchProgressMessageView != null) {
                patchProgressMessageView.setText(msg);
            } else {
                patchProgressDialog.setMessage(msg);
            }
            if (patchProgressBar != null) {
                if (permille >= 0) {
                    patchProgressBar.setIndeterminate(false);
                    patchProgressBar.setProgress(Math.max(0, Math.min(1000, permille)));
                } else {
                    patchProgressBar.setIndeterminate(true);
                }
            }
        } catch (RuntimeException ignored) {
        }
    }

    private void showPatchProgressDialog(String msg) {
        if (isFinishing() || isDestroyed()) return;
        dismissPatchProgressDialog();
        patchProgressDialog = new AlertDialog.Builder(this)
                .setTitle("请稍候")
                .setMessage(msg)
                .setCancelable(false)
                .create();
        try {
            patchProgressDialog.show();
        } catch (RuntimeException ignored) {
            patchProgressDialog = null;
        }
    }

    private void dismissPatchProgressDialog() {
        if (patchProgressDialog != null) {
            try { patchProgressDialog.dismiss(); } catch (Throwable ignored) {}
            patchProgressDialog = null;
        }
        patchProgressMessageView = null;
        patchProgressBar = null;
    }

    private void showPatchImportResultDialog(
            PatchImportManager.ImportResult res,
            boolean isAssetsPak,
            String selectedDisplayName) {
        dismissPatchProgressDialog();
        if (isFinishing() || isDestroyed()) return;
        if (res != null && res.status == PatchImportManager.Status.CANCELLED) {
            Toast.makeText(this, isAssetsPak ? "已取消导入基础资源包" : "已取消导入补丁", Toast.LENGTH_SHORT).show();
            return;
        }
        if (res != null && res.status == PatchImportManager.Status.OK) {
            if (isAssetsPak && startupGateBlocking) {
                if (!restartApplicationCleanly()) {
                    showManualRestartGuidanceDialog("基础资源包导入成功，但无法自动重启。请点击「重试重启」或退出后手动重新打开应用。");
                }
                return;
            }
            dismissPatchResultDialog();
            String title = isAssetsPak ? "基础资源包导入成功" : "热更补丁已暂存";
            String msg;
            if (isAssetsPak) {
                long mb = res.installedBytes / (1024L * 1024L);
                msg = "基础资源包（" + mb + " MB）校验通过并已安装，重启游戏后生效（旧版热更补丁将自动停用）。";
            } else {
                PatchImportManager.PatchMetadata m = res.metadata;
                msg = "补丁 " + (m != null ? (m.patchId + " v" + m.patchVersion) : "")
                        + " 已暂存，重启后尝试启用。"
                        + (m == null ? "" : "\n" + PatchFeedback.guidance(m))
                        + "\n连续两次未完成验证，下次启动将停用补丁。";
            }
            patchResultDialog = new AlertDialog.Builder(this)
                    .setTitle(title)
                    .setMessage(msg)
                    .setPositiveButton("立即重启生效", (d, w) -> {
                        if (!restartApplicationCleanly()) {
                            showManualRestartGuidanceDialog("文件已就绪，但无法自动重启。请点击「重试重启」或退出后手动重新打开应用以生效。");
                        }
                    })
                    .setNegativeButton("稍后重启", null)
                    .create();
            try { patchResultDialog.show(); } catch (RuntimeException ignored) { patchResultDialog = null; }
        } else {
            dismissPatchResultDialog();
            String title = isAssetsPak ? "基础资源包导入失败" : "热更补丁安装失败";
            String reason = describePatchFailure(res, isAssetsPak, selectedDisplayName);
            patchResultDialog = new AlertDialog.Builder(this)
                    .setTitle(title)
                    .setMessage(reason)
                    .setPositiveButton("确定", null)
                    .create();
            try { patchResultDialog.show(); } catch (RuntimeException ignored) { patchResultDialog = null; }
        }
    }

    private static String describePatchFailure(
            PatchImportManager.ImportResult res,
            boolean isAssetsPak,
            String selectedDisplayName) {
        if (res == null) return "未知错误，请重试。";
        if (isAssetsPak && res.detail != null && (res.detail.contains("热更补丁")
                || res.detail.contains("插件 / DLC")
                || res.detail.contains("客户端安装包")
                || res.detail.contains("可用存储空间不足"))) {
            return res.detail;
        }
        String filePrefix = (isAssetsPak && selectedDisplayName != null && !selectedDisplayName.isEmpty()
                && !"unknown".equals(selectedDisplayName))
                ? ("所选文件：" + selectedDisplayName + "\n\n")
                : "";
        switch (res.status) {
            case INCOMPATIBLE_NATIVE_ABI:
                return "此补丁需要更新客户端本体（需要原生 ABI v" + res.requiredNativeAbi
                        + "，当前客户端为 ABI v" + res.currentNativeAbi + "）。请安装新版客户端 APK。";
            case INTEGRITY_MISMATCH:
                return "补丁文件完整性校验（SHA-256）失败，文件可能已损坏或不完整。";
            case INVALID_MANIFEST:
                return "补丁缺少有效的 patch.json 清单文件（必须包含完整的 sha256 校验表）。";
            case INVALID_ENTRIES:
                return isAssetsPak
                        ? (filePrefix + "资源包缺少必要目录或资源文件（te4-assets.pak 需包含游戏图片与字体资源，或完整版基础目录）或包含非法路径。")
                        : "补丁包含不允许的路径、引擎/模块清单文件或二进制文件。";
            case INVALID_ARCHIVE:
                return isAssetsPak
                        ? (filePrefix + "所选文件不是有效的未压缩 ZIP32 格式 te4-assets.pak。\n\n提示：请确认选择的是 te4-assets.pak（热更补丁请用 .teap 入口，插件/汉化请用 Addons 入口）。")
                        : "所选文件不是有效的 ZIP / .teap 补丁包。";
            case LIMIT_EXCEEDED:
                return filePrefix + "文件体积或条目数超出安全上限。";
            case IO_ERROR:
            default:
                return filePrefix + "读取或写入文件失败，请检查存储空间后重试。";
        }
    }

    @Override
    protected String[] getLibraries() {
        return new String[] {
            "SDL3",
            "main"
        };
    }
}
