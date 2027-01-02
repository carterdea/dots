---
name: narrow-react-prop-types
description: Narrow React component prop types to match live code paths. Use when writing, reviewing, or refactoring components with many optional props, optional callbacks like `onSelect?.()`, `?? []` fallbacks, or props widened to suit stories, tests, or mocks.
---

# Narrow React Prop Types

**Live call sites define the props. Stories, tests, and mocks adapt to them.** Every optional prop is a state the component has to handle, so the type should allow only the states the app really enters.

## 1. Find the live call sites

Search for every use of the component, its exported prop type, and the child primitives it shares. Sort them before touching a type:

- **Live:** routes, wired components, providers, hooks, package exports, and shared components those use.
- **Support:** stories, tests, fixtures, mocks, and demos. These never justify an optional prop.

## 2. Classify each prop

| Live call sites | Prop becomes |
| --- | --- |
| All pass it | Required |
| All pass it, but the value can be empty | Required and nullable: `focusedItem: Item \| null`, not `focusedItem?: Item` |
| Some omit it, and the omission means something at runtime | Optional |
| None pass it | Removed |
| Some props only ever appear together | A discriminated union |

If a control always renders, its handler is required. A visible menu item that calls `onRename?.()` is a button that does nothing.

## 3. Derive types instead of restating them

Take types from the live source: `Parameters<typeof fn>[0]`, `ReturnType<typeof fn>`, `Extract<Union, Shape>`. State setters are `React.Dispatch<React.SetStateAction<T>>`, not `(value: T) => void`. Write `useState<DialogState>(...)` when inference would widen the state.

## 4. Follow the change all the way through

Stopping at the exported type is the usual mistake. Once it is narrow:

- Tighten the row, menu, and button children that were optional only because the parent was.
- Update every variant that shares the prop type.
- Delete the fallbacks that no longer have a case:

```ts
onRename?.(id, name)                              // onRename(id, name)
new Set(expandedIds ?? defaultExpandedIds ?? [])  // new Set(expandedIds)
items && items.length > 0                         // items.length > 0
```

## 5. Fix what breaks on the right side

- **A story or test breaks:** give it realistic props. If that gets verbose, add a fixture in support code.
- **A live call site breaks:** fix the call site, or go back to step 2 if you misread it.

Never make a prop optional again to clear an error. Lefthook runs the typecheck on commit and push, so don't run it yourself.

## Done when

- Every optional prop that remains has a live call site that omits it, and you can name it.
- No `?.()` call or `??` fallback is left covering a state the type rules out.
