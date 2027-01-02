# The Control Panel

The picker answers "which direction"; the panel answers "which value". Add it whenever the brief has a number you would otherwise pick for Carter: duration, easing, spring bounce, stagger, blur, radius, spacing, opacity, scale, offset. Hardcoded, it is one guess; on a slider, it settles in ten seconds.

## What goes on it

- **Every number the variant would shrug at.** If you typed `200ms` because it seemed about right, it is a slider.
- **Ranges wide enough to be wrong.** A duration slider that stops at 300ms hides that 400ms is too slow. Bracket the plausible answer on both sides.
- **Easing as a select** of named curves from `emil-design-eng`, or a bezier editor if the tooling has one.
- **A speed multiplier on anything that moves:** 1x, 0.5x, 0.25x. Divide the duration by the speed so the curve keeps its shape.
- **Nothing else.** If a value is not in question, leave it in the code.

In a React route, [DialKit](https://github.com/joshpuckett/dialkit) gives sliders, selects, and curve editors with no panel to build; check its current version before adding it. Everywhere else, plain `<input type="range">` and `<select>`. Never build a custom panel.

## Two rules

**Controls write CSS variables, not framework state.** Set them on the prototype root so nothing re-renders on input; a stuttering slider reads as a bad animation.

```js
root.style.setProperty('--duration', `${value / speed}ms`);
```

**The number is visible and copyable.** Show each current value next to its control, and add a button that copies the whole config in one line:

```
duration: 180ms · ease: cubic-bezier(0.32, 0.72, 0, 1) · scale: 0.97
```

That line is what the decision in step 7 is written from.

## Placement

Top-right, fixed, clear of the picker. Same posture as the picker: neutral harness chrome, no project tokens. If a variant occupies the top-right, move the panel to top-left. Replay stays on the picker's `R`; the panel applies values live.
