// AUTO-GENERATED — DO NOT EDIT.
// Produced by `cd tools && dart run :xtask contract`.
//
// The graph's kinds as types alone, for the FRX Map's page script,
// which is a program of its own and cannot import contract.ts. The
// same unions, from the same Dart enums, as contract.ts derives from
// NODE_KINDS and EDGE_KINDS.

/** What a node of `frx graph --json` is — `NodeKind` in graph_model.dart. */
export type NodeKind = 'substate' | 'action' | 'page' | 'selector' | 'service' | 'persistor' | 'consumer' | 'field';

/** How two nodes relate — `EdgeKind` in graph_model.dart. */
export type EdgeKind = 'writes' | 'dispatches' | 'navigates' | 'reads' | 'restores' | 'builds' | 'waitsFor' | 'uses';
