---
title: Preflight, uploads and review submissions
description: Choose builds and actions per store, check each confirmation and recover from uncertain submissions or expired staged files.
---

# Preflight and submission

![Release settings for a sample app](../assets/publish.png)

## Choose packages and actions

Android targets with the same package name share an APK by default. Expand a store to change its package. For iOS, match the IPA to the bundle ID.

OPPO, vivo, Tencent MyApp and Xiaomi allow two APKs. Choose distinct 32-bit and 64-bit files in that order. Match the package name, version name and signing identity. Use **恢复跟随共用包** to return to the shared package.

The app autosaves one draft per app. Under **准备发布** (Prepare release), enter common release notes and set the default action. Use **单独编辑** for a store-specific note. Shared changes skip individual overrides. Select **改用通用说明** or **恢复跟随统一方式** to restore shared notes or the default action. Check each target.

After verification, the app reads store details. Missing fields may reuse confirmed data for the same binding and account revision. Expand a channel to see all groups under **商店资料**. Each existing value shows its source. Select **修改** to edit it or **恢复原值** to undo an override. Fill in missing values directly. Refreshing keeps your edits. Clearing the draft keeps confirmed history. For Xiaomi, a blank privacy URL is omitted. Check any icon extracted from the APK at preflight.

- **仅上传** (Upload only) stages a build by default. [Xiaomi](./channels/xiaomi.html) submits on upload. Choose review or remove it.
- **商店预约上架** schedules availability after approval. Check eligibility and Beijing time. Submission starts immediately. Review and distribution may delay availability.
- [Apple](./channels/apple.html) manual release after approval requires a separate confirmation.

## Confirm preflight

**开始预检** queries stores. Verify each account, build, version and action. Fix or remove failing targets and repeat preflight. Check any prompts about signatures, Xiaomi artwork, an Apple draft or build, and version differences. If unsure, go back and investigate.

| Confirmation | Effect |
| --- | --- |
| 确认真实上传 | Stage files. Later select **继续提审** and check the details before **确认真实提审** |
| 确认真实上传并提审 | Run each target's action. Check which targets will submit and which will only upload |
| 确认使用已有构建提审 | All targets reuse verified Apple builds. Submit without another IPA upload |

A final recheck must pass before batch creation. Read the [integration limits](https://github.com/zhangheng2022/AppPublisher/blob/main/docs/store-research.md#m6-接口验收). Keep passwords, tokens and signed temporary URLs out of notes and store fields.

## Check a submission

1. Find the original batch, store and account in **发布记录** (Release history). If uncertain, select **查询提交结果** (Check submission). Avoid creating a duplicate batch. Automatic and manual checks both wait until the rate limit expires, including after restart.
2. If still unknown, check uploaded files and submissions in the portal. Enter the full identifier and all builds. For two APKs enter 32-bit then 64-bit, e.g. `25 / 26`. Leave the task open if evidence is incomplete.
3. Choose **已确认商店受理** only for a review request actually sent and accepted. If you verified that no review was submitted, **确认未提审，结束任务** closes the local task without undoing store actions. Once accepted, [track the review](./review.html).

## Failed or expired files

- If a definite failure offers **重试此目标** (Retry this target), fix the cause and wait out rate limits before retrying that target.
- After restarting, check any requested staged filename and build number in the portal. Only choose **已核实有效，继续** if valid.
- If expired, use **标记暂存已过期**. Review the original action before **重新上传**. **确认重传** uploads only expired files and resumes the action, which may submit for review.
