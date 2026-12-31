---
title: Track store reviews, rejections and release
description: Check each review, record portal findings, release an approved Apple version and resubmit rejected changes from a draft.
---

# Review and release

![Release history with synthetic accounts](../assets/history.png)

For staged uploads use **继续提审** (Continue to review). If receipt is uncertain, [check the submission](./publish.html#check-a-submission) first. **人工核实** records review status and cannot authorize release.

## Track a review

1. Open a batch from Apps, app details or **发布记录** (Release history). Select a status count or filter by app and store.
2. After acceptance the app checks each target automatically. Quitting stops checks. Relaunching catches up on due checks. Navigating or filtering does not pause them. Use **刷新审核状态** to refresh now. Respect rate limits. Failed checks retain the last result.
3. **待办** (Needs action) takes priority for verification, rejections and manual releases. **执行中** (In progress) includes uploads, reviews and pending releases. **已结束** (Finished) requires every target to finish.

## Delete release records

Choose **删除记录** in batch details or **批量删除** in release history. Select all covers eligible batches on the current page. Changing pages or filters clears your selection. A batch stays locked until every channel has finished uploading, review and release.

Check all channels before confirming. Even when filtering by one channel, deletion hides the entire batch. The underlying records remain, with no restore option in the app. Apps, drafts, packages and store status are unaffected.

## Release manually

Only Apple supports manual release, one target at a time. Choose **立即上架** (Release now), check account, listing, version and build, then **确认真实上架** (Confirm live release). Allow time for distribution. If the receipt is lost, check progress only. Do not resend from the portal.

## Record a portal check

For Xiaomi or incomplete evidence, check the portal. In **人工核实**, match the identifier, version and all build numbers, including both APKs if applicable. Select the observed status and **确认保存**. Manual listings count separately. Corrections preserve the original entry. Notes are stored locally, so omit secrets.

Manual findings remain when the API cannot confirm the result. Investigate conflicts. To stop handling a manually recorded rejection, use **⋯ → 结束处理**. This clears the action item while keeping the reason and history. Drafts and store state stay unchanged.

## Resubmit after rejection

Read the reason and fix the details or replace the package. **带回草稿** (Return to draft) keeps shared notes and other targets. Compare any existing entry for the same store. Alternatively start a release with the original build number.

A manual record cannot authorize a release. Preflight matches the latest rejected build for this app, store and account. Check the original task ID and package before confirming. Android uploads again and stores may refuse the same number. For Apple metadata rejections, you may confirm reuse of a valid build in an editable draft. Check the portal if review results overlap.

Only acceptance of the linked submission marks the original as resubmitted. Use **查看新批次** to follow it. Saving, queuing, cancelling or failing leaves the rejection open.

Navigation moves from the side to the top in narrow windows. Use Tab and Enter. The theme follows the system.
