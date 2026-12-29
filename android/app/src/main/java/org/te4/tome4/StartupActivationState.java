package org.te4.tome4;

/** Process state owned by the main looper, independent of the current Activity and its dialogs. */
enum StartupActivationState {
    NOT_STARTED,
    IN_PROGRESS,
    CODE_FAILED,
    CODE_RESTART,
    BASE_MISSING,
    BASE_INSTALLED,
    BASE_RESTART_REQUIRED,
    READY,
    FAILED;

    StartupActivationState afterBaseImport(boolean installed) {
        return this == BASE_MISSING && installed ? BASE_INSTALLED : this;
    }

    boolean needsBaseRestart() {
        return this == BASE_INSTALLED || this == BASE_RESTART_REQUIRED;
    }

    StartupActivationState afterRestartAttempt() {
        return this == BASE_INSTALLED ? BASE_RESTART_REQUIRED : this;
    }
}
