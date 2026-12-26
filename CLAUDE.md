# package-media Agent Instructions

## mpv 源码改动

- 对 mpv 源码的改动一律直接提交到 `openplayx/mirror-mpv` 的 `opx-main`，不另开分支，再更新 `tool/build_mpv.sh` 的 `MPV_REVISION`；不在本仓库新增或修改 `.patch` / `.diff` 文件，构建脚本也不新增 `git apply`、`patch` 步骤。`test/no_local_patches_test.dart` 会检查，不得通过往例外表里加条目绕过。
- 只针对个别平台的改动，在 mpv 源码里用条件（如 `HAVE_IOS_GL`）限定，不靠按平台打补丁。
- 更新 `MPV_REVISION` 会改变所有平台的 SDK 指纹，需要重新编译发布全部 SDK 并更新 App 的 `native-sdk.lock.json`；没有准备好统一编译时，只推 `opx-main`，先不更新 `MPV_REVISION`（构建按固定提交拉取，不受影响）。
- 遗留：`tool/patches/` 现有的 6 个补丁已作为提交放进 `opx-main`（`e2538baa`），在下次统一编译前保留。届时更新 `MPV_REVISION`，删除 `tool/patches/`、`build_mpv.sh` 中的 `git apply` 和指纹里的补丁文件，清空测试里的例外表，并更新 README 中的补丁说明。
