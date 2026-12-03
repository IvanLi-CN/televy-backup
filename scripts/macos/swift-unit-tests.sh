#!/usr/bin/env bash
set -euo pipefail

root_dir="$(git rev-parse --show-toplevel)"

out_dir="${OUT_DIR:-$root_dir/target/swift-unit-tests}"
mkdir -p "$out_dir"

sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
swiftc="$(xcrun --find swiftc)"

bin_mount_helper_installation="$out_dir/snapshot-mount-helper-installation-tests"
"$swiftc" -sdk "$sdk_path" \
  "$root_dir/macos/TelevyBackupApp/SnapshotMountHelperInstallation.swift" \
  "$root_dir/macos/TelevyBackupAppTests/SnapshotMountHelperInstallationTests.swift" \
  -o "$bin_mount_helper_installation"
"$bin_mount_helper_installation"

bin_mount_helper_readiness="$out_dir/snapshot-mount-helper-readiness-tests"
"$swiftc" -sdk "$sdk_path" \
  "$root_dir/macos/TelevyBackupApp/SnapshotMountHelperReadiness.swift" \
  "$root_dir/macos/TelevyBackupApp/SnapshotMountHelperInstallation.swift" \
  "$root_dir/macos/TelevyBackupAppTests/SnapshotMountHelperReadinessTests.swift" \
  -o "$bin_mount_helper_readiness"
"$bin_mount_helper_readiness"

bash "$root_dir/scripts/macos/test-snapshot-operation-feedback.sh"

search_file() {
  local pattern="$1"
  local path="$2"
  if command -v rg >/dev/null 2>&1; then
    rg -n "$pattern" "$path"
  else
    grep -En "$pattern" "$path"
  fi
}

search_stdin() {
  local pattern="$1"
  if command -v rg >/dev/null 2>&1; then
    rg -n "$pattern"
  else
    grep -En "$pattern"
  fi
}

search_stdin_quiet() {
  local pattern="$1"
  if command -v rg >/dev/null 2>&1; then
    rg -n "$pattern" >/dev/null
  else
    grep -En "$pattern" >/dev/null
  fi
}

# SettingsWindow is daemon-facing UI and must stay on control IPC. Keep this red-capable seam
# close to the existing Swift checks so a future edit cannot silently reintroduce the CLI process
# boundary that caused signal=9 failures.
if search_file 'runCommandCapture|cliPath\(' "$root_dir/macos/TelevyBackupApp/SettingsWindow.swift"; then
  echo "SettingsWindow must not invoke the CLI" >&2
  exit 1
fi

# AppModel refreshes shared settings after launch and backup completion. Keep that path on the
# daemon control socket too; otherwise a background refresh can reintroduce the signal=9 failure
# even though the Settings window itself is IPC-only.
refresh_settings_source="$(sed -n '/private func refreshSettings(withSecrets:/,/func openSettingsWindow/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if printf '%s\n' "$refresh_settings_source" | search_stdin 'runCommandCapture|cliPath\('; then
  echo "AppModel.refreshSettings must not invoke the CLI" >&2
  exit 1
fi
if ! printf '%s\n' "$refresh_settings_source" | search_stdin_quiet 'ControlIPCClient\.request'; then
  echo "AppModel.refreshSettings must use ControlIPCClient" >&2
  exit 1
fi

# Product-managed daemon recovery must stay on the CLI service contract. A direct kickstart
# bypasses enable/bootstrap and regresses after complete exit unloads the LaunchAgent.
daemon_start_source="$(sed -n '/func ensureDaemonRunning()/,/private func scheduleDaemonIpcRetry/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if printf '%s\n' "$daemon_start_source" | search_stdin 'kickstartLaunchAgent\(label: "com\.ivan\.televybackup\.daemon"'; then
  echo "ensureDaemonRunning must not directly kickstart the product-managed service" >&2
  exit 1
fi
if ! printf '%s\n' "$daemon_start_source" | search_stdin_quiet 'startProductManagedDaemonViaCLI'; then
  echo "ensureDaemonRunning must use the CLI for product-managed service recovery" >&2
  exit 1
fi
managed_start_line="$(printf '%s\n' "$daemon_start_source" | search_stdin 'startProductManagedDaemonViaCLI' | head -1 | cut -d: -f1)"
ready_probe_line="$(printf '%s\n' "$daemon_start_source" | search_stdin 'waitForDaemonIpcReady\(timeoutSeconds: 0\.05\)' | head -1 | cut -d: -f1)"
if [[ -z "$managed_start_line" || -z "$ready_probe_line" || "$managed_start_line" -ge "$ready_probe_line" ]]; then
  echo "ensureDaemonRunning must reconcile a product-managed service before accepting ready IPC" >&2
  exit 1
fi
if printf '%s\n' "$daemon_start_source" | search_stdin 'requiresSnapshotAccessRegistrationBarrier'; then
  echo "Snapshot Access registration failure must not block daemon startup" >&2
  exit 1
fi

# Opening the status popover must never wait on daemon startup or IPC readiness. The daemon start
# CLI polls up to 5s and the GUI readiness probe spins up to 2s, so a click that ran them
# synchronously delayed the popover by seconds whenever the daemon control plane was busy.
popover_open_source="$(sed -n '/private func showPopover/,/private func closePopover/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if printf '%s\n' "$popover_open_source" | search_stdin 'ensureDaemonRunning|ensureStatusStreamRunning|waitForDaemonIpcReady|runCommandCapture|cliPath\('; then
  echo "showPopover must not block on daemon runtime recovery" >&2
  exit 1
fi
if ! printf '%s\n' "$popover_open_source" | search_stdin_quiet 'recoverRuntimeFromPopover'; then
  echo "showPopover must delegate daemon recovery to recoverRuntimeFromPopover" >&2
  exit 1
fi

popover_content_source="$(sed -n '/struct OverviewView: View/,/private func networkSection/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if printf '%s\n' "$popover_content_source" | search_stdin 'ensureDaemonRunning|ensureStatusStreamRunning'; then
  echo "OverviewView.onAppear must not block on daemon runtime recovery" >&2
  exit 1
fi
if ! printf '%s\n' "$popover_content_source" | search_stdin_quiet 'recoverRuntimeFromPopover'; then
  echo "OverviewView.onAppear must delegate daemon recovery to recoverRuntimeFromPopover" >&2
  exit 1
fi

# The blocking daemon phase must live on the serial recovery queue, never on the caller's thread.
runtime_recovery_source="$(sed -n '/func recoverRuntimeFromPopover/,/^    }$/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if ! printf '%s\n' "$runtime_recovery_source" | search_stdin_quiet 'runtimeRecoveryQueue\.async'; then
  echo "recoverRuntimeFromPopover must run daemon recovery on the runtime recovery queue" >&2
  exit 1
fi
if printf '%s\n' "$runtime_recovery_source" | search_stdin 'DispatchQueue\.main\.sync|Thread\.sleep|waitForDaemonIpcReady'; then
  echo "recoverRuntimeFromPopover must not wait on daemon readiness inline" >&2
  exit 1
fi

# The daemon IPC retry loop used to run the blocking daemon start on the main thread, freezing the
# menu bar for seconds per attempt during an outage.
daemon_retry_source="$(sed -n '/private func scheduleDaemonIpcRetry/,/private func runAfterDaemonReady/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if printf '%s\n' "$daemon_retry_source" | search_stdin 'main\.asyncAfter\(deadline: \.now\(\) \+ 3\.2, execute: work\)'; then
  echo "scheduleDaemonIpcRetry must not run daemon start on the main thread" >&2
  exit 1
fi
if ! printf '%s\n' "$daemon_retry_source" | search_stdin_quiet 'runtimeRecoveryQueue\.async\(execute: work\)'; then
  echo "scheduleDaemonIpcRetry must run daemon start on the runtime recovery queue" >&2
  exit 1
fi
# The delay hop only schedules the work item; the blocking start must stay inside it, so nothing
# after the timer line may call ensureDaemonRunning directly (e.g. a trailing-closure rewrite).
daemon_retry_tail="$(printf '%s\n' "$daemon_retry_source" | awk '/asyncAfter\(deadline: \.now\(\) \+ 3\.2\)/{found=1} found')"
if printf '%s\n' "$daemon_retry_tail" | search_stdin 'ensureDaemonRunning'; then
  echo "scheduleDaemonIpcRetry must not run daemon start inline after the retry delay" >&2
  exit 1
fi

# CLI daemon stop owns product-managed LaunchAgent teardown. The GUI's follow-up bootout must be
# idempotent when the CLI already unloaded that service, otherwise complete exit re-enables it.
shutdown_source="$(sed -n '/func stopRuntimeResources(fullyStopDaemon:/,/private struct RateSample/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if ! printf '%s\n' "$shutdown_source" | search_stdin_quiet 'unload\.status != 0 && !launchctlFailureIndicatesMissingService\(unload\)'; then
  echo "complete exit must treat an already-unloaded LaunchAgent as success" >&2
  exit 1
fi

status_stream_source="$(sed -n '/func ensureStatusStreamRunning()/,/private func stopStatusPollIfNeeded/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if printf '%s\n' "$status_stream_source" | search_stdin 'requiresSnapshotAccessRegistrationBarrier'; then
  echo "Snapshot Access registration failure must not block status streaming" >&2
  exit 1
fi

# Ad-hoc signature detection must not use the command runner's product environment builder,
# because that builder asks for the signature classification and would recurse during launch.
signature_probe_source="$(sed -n '/private var isAdHocSignedMainApp/,/private func embeddedSnapshotAccessAppPath/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if ! printf '%s\n' "$signature_probe_source" | search_stdin_quiet 'applyProductEnvironment: false'; then
  echo "Ad-hoc signature detection must run without rebuilding the product command environment" >&2
  exit 1
fi

# launchctl bootstrap may return before the helper creates its socket. The migration commit must
# remain behind the helper readiness check or the app rolls back with snapshot_access.unavailable.
launchctl_snapshot_access_source="$(sed -n '/private func performLaunchctlSnapshotAccessRegistration/,/private func unregisterStaleSnapshotAccessAgentRegistration/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if ! printf '%s\n' "$launchctl_snapshot_access_source" | search_stdin_quiet 'waitForEmbeddedSnapshotAccess'; then
  echo "launchctl Snapshot Access registration must wait for the helper before committing migration" >&2
  exit 1
fi
wait_line="$(printf '%s\n' "$launchctl_snapshot_access_source" | search_stdin 'waitForEmbeddedSnapshotAccess' | head -1 | cut -d: -f1)"
commit_line="$(printf '%s\n' "$launchctl_snapshot_access_source" | search_stdin 'snapshot-access.*commit-migration' | head -1 | cut -d: -f1)"
if [[ -z "$wait_line" || -z "$commit_line" || "$wait_line" -ge "$commit_line" ]]; then
  echo "launchctl Snapshot Access migration commit must follow helper readiness" >&2
  exit 1
fi

# FileManager.mountedVolumeURLs can lag for a user-owned WebDAV mount. The Finder browse path
# must verify the kernel mount table instead of treating that lag as a mount failure and cleaning
# up the session immediately.
browse_mount_source="$(sed -n '/private func mountedBrowseVolumePaths()/,/private func unmountBrowseVolume/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if ! printf '%s\n' "$browse_mount_source" | search_stdin_quiet 'getmntinfo'; then
  echo "WebDAV browse mount verification must inspect the system mount table" >&2
  exit 1
fi
browse_mount_lifecycle_source="$(sed -n '/private func waitForMountedBrowseVolume/,/private func unmountBrowseVolume/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if printf '%s\n' "$browse_mount_lifecycle_source" | search_stdin 'mountedVolumeURLs'; then
  echo "WebDAV browse mount lifecycle must not use the lagging FileManager mount list" >&2
  exit 1
fi
if ! printf '%s\n' "$browse_mount_lifecycle_source" | search_stdin_quiet 'mountedBrowseVolumePaths'; then
  echo "WebDAV browse mount wait must use the kernel mount table helper" >&2
  exit 1
fi
# A WebDAV mount can be valid while a direct FileManager directory probe blocks under macOS
# TCC/Finder filesystem mediation. Mount readiness is established by the kernel table; the App
# must open Finder instead of adding an unbounded local-directory read to this lifecycle path.
if printf '%s\n' "$browse_mount_lifecycle_source" | search_stdin 'contentsOfDirectory'; then
  echo "WebDAV browse mount lifecycle must not block on a local FileManager directory probe" >&2
  exit 1
fi
if printf '%s\n' "$browse_mount_lifecycle_source" | search_stdin 'resolvingSymlinksInPath'; then
  echo "WebDAV browse mount lifecycle must not resolve symlinks on a disappearing mount" >&2
  exit 1
fi

# Finder may briefly keep a GUI-owned WebDAV mount busy during an explicit eject. The App must
# retain the normal unmount path but provide Disk Arbitration's force fallback for that action.
unmount_source="$(sed -n '/private func unmountBrowseVolume/,/private func waitForBrowseVolumeUnmount/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if ! printf '%s\n' "$unmount_source" | search_stdin_quiet 'diskutil'; then
  echo "WebDAV browse eject must retain a diskutil fallback for Finder-busy mounts" >&2
  exit 1
fi
if ! printf '%s\n' "$unmount_source" | search_stdin_quiet 'unmount.*force'; then
  echo "WebDAV browse eject must use diskutil unmount force for Finder-busy mounts" >&2
  exit 1
fi

main_window_source="$(sed -n '/struct MainWindowRootView/,/private func toggleSidebar/p' "$root_dir/macos/TelevyBackupApp/MainWindow.swift")"
if ! printf '%s\n' "$main_window_source" | search_stdin_quiet 'ToastPill'; then
  echo "MainWindowRootView must render browse success and failure toasts" >&2
  exit 1
fi
target_row_browse_source="$(sed -n '/private struct TargetListRow/,/private struct TargetDetailView/p' "$root_dir/macos/TelevyBackupApp/MainWindow.swift")"
if ! printf '%s\n' "$target_row_browse_source" | search_stdin_quiet 'SnapshotBrowseIssue'; then
  echo "Target list browse actions must expose actionable failure state" >&2
  exit 1
fi
if ! printf '%s\n' "$target_row_browse_source" | search_stdin_quiet 'Browse backups in Finder'; then
  echo "Target list context menu must expose backup browsing in Finder" >&2
  exit 1
fi
if ! printf '%s\n' "$target_row_browse_source" | search_stdin_quiet 'Open target folder in Finder'; then
  echo "Target list context menu must expose the target folder in Finder" >&2
  exit 1
fi
if ! printf '%s\n' "$target_row_browse_source" | search_stdin_quiet 'Eject backup volume'; then
  echo "Target list context menu must expose conditional backup volume ejection" >&2
  exit 1
fi
if ! printf '%s\n' "$target_row_browse_source" | search_stdin_quiet 'if isMounted'; then
  echo "Target list context menu must hide backup volume ejection until a mount is active" >&2
  exit 1
fi

target_detail_source="$(sed -n '/private var detail: some View/,/private var sidebar: some View/p' "$root_dir/macos/TelevyBackupApp/MainWindow.swift")"
if ! printf '%s\n' "$target_detail_source" | search_stdin_quiet 'target-detail-'; then
  echo "Target detail browse state must be isolated by target identity" >&2
  exit 1
fi

menu_bar_browse_source="$(sed -n '/private func showQuickActionMenu()/,/private func configurePopoverWindowIfNeeded/p' "$root_dir/macos/TelevyBackupApp/TelevyBackupApp.swift")"
if ! printf '%s\n' "$menu_bar_browse_source" | search_stdin_quiet 'Browse Backups in Finder'; then
  echo "Menu bar quick actions must expose target-scoped backup browsing" >&2
  exit 1
fi
if ! printf '%s\n' "$menu_bar_browse_source" | search_stdin_quiet 'Eject Backup Volume'; then
  echo "Menu bar quick actions must expose target-scoped backup volume ejection" >&2
  exit 1
fi
if ! printf '%s\n' "$menu_bar_browse_source" | search_stdin_quiet 'filter.*showsEject'; then
  echo "Menu bar quick actions must hide ejection until a target volume is mounted" >&2
  exit 1
fi
if ! printf '%s\n' "$menu_bar_browse_source" | search_stdin_quiet 'representedObject'; then
  echo "Menu bar browse/eject actions must retain their target identity" >&2
  exit 1
fi

bin_rebind="$out_dir/import-bundle-rebind-logic-tests"
"$swiftc" \
  -sdk "$sdk_path" \
  -O \
  -o "$bin_rebind" \
  "$root_dir/macos/TelevyBackupApp/ImportBundleRebindLogic.swift" \
  "$root_dir/macos/TelevyBackupAppTests/ImportBundleRebindLogicTests.swift"
"$bin_rebind"

bin_progress="$out_dir/backup-progress-projection-tests"
"$swiftc" \
  -sdk "$sdk_path" \
  -O \
  -o "$bin_progress" \
  "$root_dir/macos/TelevyBackupApp/StatusModels.swift" \
  "$root_dir/macos/TelevyBackupApp/BackupProgressProjection.swift" \
  "$root_dir/macos/TelevyBackupAppTests/BackupProgressProjectionTests.swift"
"$bin_progress"

bin_status_store="$out_dir/status-store-tests"
"$swiftc" \
  -sdk "$sdk_path" \
  -O \
  -framework Combine \
  -o "$bin_status_store" \
  "$root_dir/macos/TelevyBackupApp/StatusModels.swift" \
  "$root_dir/macos/TelevyBackupApp/StatusStore.swift" \
  "$root_dir/macos/TelevyBackupAppTests/StatusStoreTests.swift"
"$bin_status_store"

bin_command_environment="$out_dir/command-environment-selection-tests"
"$swiftc" \
  -sdk "$sdk_path" \
  -O \
  -o "$bin_command_environment" \
  "$root_dir/macos/TelevyBackupApp/CommandEnvironmentSelection.swift" \
  "$root_dir/macos/TelevyBackupAppTests/CommandEnvironmentSelectionTests.swift"
"$bin_command_environment"

# Each executable keeps its own @main and process state. Only the unchanged
# application module is shared; tests retain access to internal declarations.
# isolated is a reference mode for controlled performance comparisons.
swift_test_build_mode="${TELEVYBACKUP_SWIFT_TEST_BUILD_MODE:-shared}"
case "$swift_test_build_mode" in shared|isolated) ;; *) echo "Invalid Swift test build mode" >&2; exit 2 ;; esac
shared_module_ready=false
compile_app_test() {
  local output="$1"
  shift
  if [[ "$swift_test_build_mode" == isolated ]]; then
    "$swiftc" -sdk "$sdk_path" -O -D TELEVYBACKUP_TESTING \
      -framework SwiftUI -framework AppKit -o "$output" \
      "$root_dir/macos/TelevyBackupApp"/*.swift "$@"
    return
  fi
  local module_dir="$out_dir/app-test-module"
  mkdir -p "$module_dir"
  if [[ "$shared_module_ready" == false ]]; then
    "$swiftc" -sdk "$sdk_path" -O -D TELEVYBACKUP_TESTING \
      -enable-testing -parse-as-library -emit-library -emit-module \
      -module-name TelevyBackupTestSupport \
      -emit-module-path "$module_dir/TelevyBackupTestSupport.swiftmodule" \
      -framework SwiftUI -framework AppKit \
      "$root_dir/macos/TelevyBackupApp"/*.swift \
      -o "$module_dir/libTelevyBackupTestSupport.dylib"
    shared_module_ready=true
  fi
  local source generated_sources=()
  for source in "$@"; do
    local generated="$module_dir/$(basename "$source")"
    { printf '@testable import TelevyBackupTestSupport\n'; cat "$source"; } > "$generated"
    generated_sources+=("$generated")
  done
  "$swiftc" -sdk "$sdk_path" -O -D TELEVYBACKUP_TESTING \
    -parse-as-library -I "$module_dir" -L "$module_dir" -lTelevyBackupTestSupport \
    -Xlinker -rpath -Xlinker "$module_dir" \
    -framework SwiftUI -framework AppKit -o "$output" "${generated_sources[@]}"
}

bin_target_presentation="$out_dir/target-presentation-tests"
compile_app_test "$bin_target_presentation" \
  "$root_dir/macos/TelevyBackupAppTests/TargetPresentationTests.swift"
"$bin_target_presentation"

bin_window_activation="$out_dir/window-activation-coordinator-tests"
compile_app_test "$bin_window_activation" \
  "$root_dir/macos/TelevyBackupAppTests/WindowActivationCoordinatorTests.swift"
"$bin_window_activation"

bin_menu_bar="$out_dir/menu-bar-presentation-tests"
compile_app_test "$bin_menu_bar" \
  "$root_dir/macos/TelevyBackupAppTests/MenuBarPresentationTests.swift"
"$bin_menu_bar"

bin_menu_bar_icon="$out_dir/menu-bar-status-item-icon-tests"
"$swiftc" \
  -sdk "$sdk_path" \
  -O \
  -framework SwiftUI \
  -framework AppKit \
  -o "$bin_menu_bar_icon" \
  "$root_dir/macos/TelevyBackupApp/MenuBarActivityState.swift" \
  "$root_dir/macos/TelevyBackupApp/BrandMark.swift" \
  "$root_dir/macos/TelevyBackupApp/MenuBarStatusItemIcon.swift" \
  "$root_dir/macos/TelevyBackupAppTests/MenuBarStatusItemIconTests.swift"
"$bin_menu_bar_icon"

"$swiftc" \
  -typecheck \
  -sdk "$sdk_path" \
  -framework SwiftUI \
  -framework AppKit \
  "$root_dir/macos/TelevyBackupApp"/*.swift

"$root_dir/scripts/macos/ui-store-static-check.sh"

bin_snapshot_presentation="$out_dir/snapshot-maintenance-presentation-tests"
"$swiftc" -sdk "$sdk_path" -D TELEVYBACKUP_TESTING \
  -framework SwiftUI -framework AppKit \
  "$root_dir/macos/TelevyBackupApp"/*.swift \
  "$root_dir/macos/TelevyBackupAppTests/SnapshotMaintenancePresentationTests.swift" \
  -o "$bin_snapshot_presentation"
"$bin_snapshot_presentation"

bin_popover="$out_dir/popover-layout-size-tests"
compile_app_test "$bin_popover" \
  "$root_dir/macos/TelevyBackupAppTests/PopoverLayoutSizeTests.swift"
"$bin_popover"

bin_demo_paths="$out_dir/ui-demo-sandbox-path-tests"
compile_app_test "$bin_demo_paths" \
  "$root_dir/macos/TelevyBackupAppTests/UIDemoSandboxPathTests.swift"
"$bin_demo_paths"

bin_snapshot_access_launchd_state="$out_dir/snapshot-access-launchd-state-tests"
"$swiftc" \
  -sdk "$sdk_path" \
  -O \
  -o "$bin_snapshot_access_launchd_state" \
  "$root_dir/macos/TelevyBackupApp/SnapshotAccessLaunchdState.swift" \
  "$root_dir/macos/TelevyBackupAppTests/SnapshotAccessLaunchdStateTests.swift"
"$bin_snapshot_access_launchd_state"

bin_snapshot_access_launch_agent="$out_dir/snapshot-access-launch-agent-tests"
"$swiftc" -sdk "$sdk_path" -framework Security \
  "$root_dir/macos/TelevyBackupApp/SnapshotAccessLaunchdState.swift" \
  "$root_dir/macos/TelevyBackupApp/SnapshotAccessLaunchAgent.swift" \
  "$root_dir/macos/TelevyBackupAppTests/SnapshotAccessLaunchAgentTests.swift" \
  -o "$bin_snapshot_access_launch_agent"
"$bin_snapshot_access_launch_agent"

bin_snapshot_inspection="$out_dir/snapshot-inspection-presentation-tests"
compile_app_test "$bin_snapshot_inspection" \
  "$root_dir/macos/TelevyBackupAppTests/SnapshotInspectionPresentationTests.swift"
"$bin_snapshot_inspection"

bin_main_window_navigation="$out_dir/main-window-navigation-tests"
compile_app_test "$bin_main_window_navigation" \
  "$root_dir/macos/TelevyBackupAppTests/MainWindowNavigationTests.swift"
"$bin_main_window_navigation"

bin_backup_failure_history="$out_dir/backup-failure-history-tests"
compile_app_test "$bin_backup_failure_history" \
  "$root_dir/macos/TelevyBackupAppTests/BackupFailureHistoryTests.swift"
"$bin_backup_failure_history"



bin_diagnostics="$out_dir/diagnostics-settings-tests"
compile_app_test "$bin_diagnostics" \
  "$root_dir/macos/TelevyBackupAppTests/DiagnosticsSettingsTests.swift" \
  "$root_dir/macos/TelevyBackupAppTests/ProductionCommandEnvironmentTests.swift"
"$bin_diagnostics"
