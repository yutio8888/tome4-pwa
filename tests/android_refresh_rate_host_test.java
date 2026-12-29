package org.te4.tome4;

import org.te4.tome4.TE4Activity.DisplayModeSpec;
import org.te4.tome4.TE4Activity.DisplayRefreshPolicy;

/**
 * Host-side regression test for Batch 71 Android display refresh-rate mode
 * selection and clamping logic in TE4Activity.DisplayRefreshPolicy.
 */
public class android_refresh_rate_host_test {
    private static int passed = 0;

    private static void check(boolean cond, String msg) {
        if (!cond) {
            throw new AssertionError("FAIL: " + msg);
        }
        passed++;
    }

    public static void main(String[] args) {
        // 1. Standard 60/90/120 Hz phone panel with a lower-res 144 Hz mode that must NEVER be selected
        DisplayModeSpec m60 = new DisplayModeSpec(1, 1080, 2400, 60.0f);
        DisplayModeSpec m90 = new DisplayModeSpec(2, 1080, 2400, 90.0f);
        DisplayModeSpec m120 = new DisplayModeSpec(3, 1080, 2400, 120.0f);
        DisplayModeSpec mWrongRes144 = new DisplayModeSpec(4, 720, 1600, 144.0f);
        DisplayModeSpec[] mixedModes = new DisplayModeSpec[] { m60, m90, m120, mWrongRes144 };

        // computeMaxRefreshRate filters strictly to current physical width x height
        check(DisplayRefreshPolicy.computeMaxRefreshRate(mixedModes, 1080, 2400, 60.0f) == 120,
                "max refresh rate at 1080x2400 must be 120 (ignoring 720x1600@144)");
        check(DisplayRefreshPolicy.computeMaxRefreshRate(mixedModes, 720, 1600, 60.0f) == 144,
                "max refresh rate at 720x1600 must be 144");

        // Selection strategy: lowest same-resolution rate >= (targetFps - 0.5f), else highest same-res
        DisplayModeSpec s30 = DisplayRefreshPolicy.selectPreferredDisplayMode(mixedModes, 1080, 2400, 30);
        check(s30 != null && s30.modeId == 1, "target 30 selects lowest same-res mode (60 Hz)");

        DisplayModeSpec s60 = DisplayRefreshPolicy.selectPreferredDisplayMode(mixedModes, 1080, 2400, 60);
        check(s60 != null && s60.modeId == 1, "target 60 selects 60 Hz mode");

        DisplayModeSpec s90 = DisplayRefreshPolicy.selectPreferredDisplayMode(mixedModes, 1080, 2400, 90);
        check(s90 != null && s90.modeId == 2, "target 90 selects 90 Hz mode");

        DisplayModeSpec s95 = DisplayRefreshPolicy.selectPreferredDisplayMode(mixedModes, 1080, 2400, 95);
        check(s95 != null && s95.modeId == 3, "target 95 selects lowest mode >= 94.5 (120 Hz)");

        DisplayModeSpec s120 = DisplayRefreshPolicy.selectPreferredDisplayMode(mixedModes, 1080, 2400, 120);
        check(s120 != null && s120.modeId == 3, "target 120 selects 120 Hz mode");

        DisplayModeSpec s144 = DisplayRefreshPolicy.selectPreferredDisplayMode(mixedModes, 1080, 2400, 144);
        check(s144 != null && s144.modeId == 3,
                "target 144 falls back to highest same-res mode (120 Hz) and never switches to 720x1600@144");

        // 2. Fractional NTSC-style panel rates (59.94 / 89.91 / 119.88 Hz)
        DisplayModeSpec f60 = new DisplayModeSpec(10, 1440, 3120, 59.94f);
        DisplayModeSpec f90 = new DisplayModeSpec(11, 1440, 3120, 89.91f);
        DisplayModeSpec f120 = new DisplayModeSpec(12, 1440, 3120, 119.88f);
        DisplayModeSpec[] fracModes = new DisplayModeSpec[] { f120, f60, f90 };

        check(DisplayRefreshPolicy.computeMaxRefreshRate(fracModes, 1440, 3120, 60.0f) == 120,
                "119.88 Hz rounds to 120 Hz");
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(fracModes, 1440, 3120, 60).modeId == 10,
                "target 60 matches 59.94 Hz within 0.5 Hz tolerance");
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(fracModes, 1440, 3120, 90).modeId == 11,
                "target 90 matches 89.91 Hz within 0.5 Hz tolerance");
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(fracModes, 1440, 3120, 120).modeId == 12,
                "target 120 matches 119.88 Hz within 0.5 Hz tolerance");

        // 3. 60/120 Hz panel without 90 Hz step
        DisplayModeSpec[] dualModes = new DisplayModeSpec[] { m60, m120 };
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(dualModes, 1080, 2400, 90).modeId == 3,
                "target 90 on 60/120 Hz panel promotes to 120 Hz");

        // 4. Single 60 Hz panel requesting 120 FPS
        DisplayModeSpec[] single60 = new DisplayModeSpec[] { m60 };
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(single60, 1080, 2400, 120).modeId == 1,
                "single 60 Hz panel returns 60 Hz mode for target 120");
        check(DisplayRefreshPolicy.computeMaxRefreshRate(single60, 1080, 2400, 60.0f) == 60,
                "single 60 Hz panel reports max 60 Hz");

        // 5. Resolution-change protection & malformed/null inputs
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(mixedModes, 0, 0, 120) == null,
                "unknown current dimensions return null instead of picking arbitrary modeId");
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(mixedModes, 1920, 1080, 120) == null,
                "no same-resolution mode returns null (never switches resolution)");
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(null, 1080, 2400, 120) == null,
                "null mode list returns null");
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(new DisplayModeSpec[0], 1080, 2400, 120) == null,
                "empty mode list returns null");

        DisplayModeSpec[] dirtyModes = new DisplayModeSpec[] {
                null,
                new DisplayModeSpec(20, 1080, 2400, Float.NaN),
                new DisplayModeSpec(21, 1080, 2400, Float.POSITIVE_INFINITY),
                new DisplayModeSpec(22, 1080, 2400, -120.0f),
                new DisplayModeSpec(23, 1080, 2400, 0.0f),
                new DisplayModeSpec(24, 1080, 2400, 120.0f),
        };
        check(DisplayRefreshPolicy.computeMaxRefreshRate(dirtyModes, 1080, 2400, 60.0f) == 120,
                "dirty modes with null/NaN/Inf/non-positive rates are safely ignored");
        check(DisplayRefreshPolicy.selectPreferredDisplayMode(dirtyModes, 1080, 2400, 120).modeId == 24,
                "dirty modes select valid 120 Hz mode");

        // 6. Fallback and clamping boundaries
        check(DisplayRefreshPolicy.computeMaxRefreshRate(null, 0, 0, 90.0f) == 90,
                "fallback refresh rate used when supported modes unavailable");
        check(DisplayRefreshPolicy.computeMaxRefreshRate(null, 0, 0, 48.0f) == 60,
                "fallback refresh rate below 60 clamps up to 60");
        check(DisplayRefreshPolicy.computeMaxRefreshRate(null, 0, 0, 360.0f) == 240,
                "fallback refresh rate above 240 clamps down to 240");
        check(DisplayRefreshPolicy.computeMaxRefreshRate(null, 0, 0, Float.NaN) == 60,
                "NaN fallback refresh rate defaults to 60");

        check(DisplayRefreshPolicy.clampTargetFps(-50) == 1, "clampTargetFps(-50) == 1");
        check(DisplayRefreshPolicy.clampTargetFps(0) == 1, "clampTargetFps(0) == 1");
        check(DisplayRefreshPolicy.clampTargetFps(1) == 1, "clampTargetFps(1) == 1");
        check(DisplayRefreshPolicy.clampTargetFps(120) == 120, "clampTargetFps(120) == 120");
        check(DisplayRefreshPolicy.clampTargetFps(240) == 240, "clampTargetFps(240) == 240");
        check(DisplayRefreshPolicy.clampTargetFps(999) == 240, "clampTargetFps(999) == 240");

        check(DisplayRefreshPolicy.clampMaxRefreshRate(Float.NaN) == 60, "clampMaxRefreshRate(NaN) == 60");
        check(DisplayRefreshPolicy.clampMaxRefreshRate(30.0f) == 60, "clampMaxRefreshRate(30) == 60");
        check(DisplayRefreshPolicy.clampMaxRefreshRate(59.94f) == 60, "clampMaxRefreshRate(59.94) == 60");
        check(DisplayRefreshPolicy.clampMaxRefreshRate(90.0f) == 90, "clampMaxRefreshRate(90) == 90");
        check(DisplayRefreshPolicy.clampMaxRefreshRate(240.0f) == 240, "clampMaxRefreshRate(240) == 240");
        check(DisplayRefreshPolicy.clampMaxRefreshRate(480.0f) == 240, "clampMaxRefreshRate(480) == 240");

        // 7. Clearing stale preferredDisplayModeId when no same-resolution mode is chosen
        check(DisplayRefreshPolicy.resolvePreferredDisplayModeId(m120) == 3,
                "resolvePreferredDisplayModeId returns chosen modeId when non-null");
        check(DisplayRefreshPolicy.resolvePreferredDisplayModeId(null) == 0,
                "resolvePreferredDisplayModeId returns 0 when chosen is null to clear stale modeId");

        System.out.println("android_refresh_rate_host_test: " + passed + " passed, 0 failed");
    }
}
