// 共享的 legacy 会话句柄 owner 注册表。
//
// 背景：legacy 共享路径（[HarnessHub.openSession]，非 independent）会把同一条
// 已激活会话的缓存句柄交给多个视图。TaskWorkPage 与 HubSessionView 各自曾用
// 一份独立的 Expando 记录「哪个 state 认领了哪个句柄」。两份表互相看不见，
// 于是一个真实交错成立：
//
//   1. HubSessionView 已挂载，正显示会话 s（activeHandle == H，已认领 H）。
//   2. TaskWorkPage 打开同一条会话 s，openSession 命中缓存返回 existing H
//      （harness_hub.dart 对已激活会话直接 return existing，不开新句柄）。
//   3. TaskWorkPage 这次 open 过期（stale），它查自己的 _owners[H] == null
//      （它确实没认领），又看到 activeHandle == H，于是 closeActiveSession
//      detach H —— 连带关掉了 HubSessionView 正持有的 H。
//
// 修复：两个视图改用这同一份注册表认领 / 查询。任何一处「只释放自己发起且
// 无人认领的句柄」的判断（例如 TaskWorkPage 的 stale 释放）都能看见另一处的
// 认领，从而绝不误伤对方正在用的句柄。
//
// 语义不变：每个 state 仍把自己的私有 owner 对象存进表里，释放时仍要求
// `identical(legacySessionOwners[handle], 自己的 owner)` 才动手。共享的只是
// 「这个句柄有没有被人认领」这个可见性，不改变任何一方自己的释放条件，也不
// 改变 stop / close / 终端行为。

/// TaskWorkPage 与 HubSessionView 共用的 legacy 句柄 owner 表。
///
/// key 是 `HarnessSessionHandle`，value 是认领它的那个 state 的私有 owner
/// 对象。`null` 表示当前没有任何视图认领这个句柄。
final Expando<Object> legacySessionOwners = Expando<Object>(
  'legacySessionOwners',
);
