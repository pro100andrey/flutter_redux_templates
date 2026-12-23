// What the views agree on about the graph: which nodes a substate owns and how
// an action is titled. Pure — the tree and the Map both read it.
import type { NodeKind } from './generated/contract';
import type { AppGraph, GraphNode } from './queries';

/**
 * What an action row is titled: the name, with whatever its id carries past
 * the substate. A private step is `InstallSkillsAction._AgentWorking`, because
 * two files in one substate can each declare an `_AgentWorking`, and two rows
 * titled alike under one substate read as one artifact listed twice. The Map
 * titles its rows by the same rule.
 */
export function actionLabel(n: GraphNode): string {
  const prefix = `action:${n.substate ?? ''}.`;
  return n.substate && n.id.startsWith(prefix) ? n.id.slice(prefix.length) : n.name;
}

/**
 * An action's title without the suffix every one of them carries:
 * `LogInWithEmailAction` → `logInWithEmail`, the name `frx add-action` takes.
 * For a list where the icon already says "action". A private step has no
 * suffix and stays as it is written.
 */
export function shortAction(label: string): string {
  return label
    .split('.')
    .map((part) => part.replace(/^([A-Z])(\w*)Action$/, (_, first, rest) => first.toLowerCase() + rest))
    .join('.');
}

/** `SelectLogIn.isWaiting` → `isWaiting`: beside its own slice the prefix is the row above. */
export function getterOf(selector: GraphNode): string {
  return selector.name.slice(selector.name.lastIndexOf('.') + 1);
}

/**
 * The node kinds a substate owns — the one statement of it. The tree lists
 * them under the substate's row, and the map folds them into it (`picture`
 * draws an edge into one as an edge into the substate); the two used to each
 * spell the rule out, and a kind added to one alone either went unlisted or
 * threw on the page.
 */
export const OWNED_KINDS: ReadonlySet<NodeKind> = new Set(['action', 'selector']);

/**
 * Each substate's actions and selectors, in the graph's order, by the
 * substate's name.
 */
export function ownedBySubstate(graph: AppGraph): Map<string, GraphNode[]> {
  return Map.groupBy(
    graph.nodes.filter((n) => OWNED_KINDS.has(n.kind) && n.substate),
    (n) => n.substate!,
  );
}
