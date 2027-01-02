# Rules

The rule catalog behind every way to use `emil-improve-animations`. Each category lists what to look for, why it's a defect, the exact replacement value, and the severity to file it under. Never approximate a curve or a duration you could copy from here.

Implementation detail lives with the builder skill: [css-techniques.md](../emil-design-eng/css-techniques.md), [framer-motion.md](../emil-design-eng/framer-motion.md), and [svg-animation.md](../emil-design-eng/svg-animation.md).

---

## 1. Purpose & frequency

The first question is never "is this animation good?" It's "should this animate at all?"

| Frequency | Verdict |
| --- | --- |
| 100+/day: keyboard shortcuts, command palette toggle, arrow-key list navigation | **No animation. Ever.** |
| Tens/day: hover effects, sidebar and list navigation | Remove, or make near-instant |
| Occasional: modals, drawers, toasts | Standard animation |
| Rare / first-time: onboarding, feedback, celebration | A delight budget exists |

Press feedback is the exception: `scale(0.97)` on `:active` is fine on any button, however often it's clicked, because it makes the interface respond sooner.

| Signal | Why | Severity |
| --- | --- | --- |
| Any transition on an element toggled by a keyboard shortcut | Repeated hundreds of times a day, motion makes the action feel delayed and disconnected from the keypress. Raycast has no open/close animation, and that is the optimal experience | HIGH |
| A fading highlight that follows arrow-key or cursor selection | Looks smoother in a demo, but trails one step behind. Direct connection beats smoothness here: make it instant | HIGH |
| A slow hover transition on a row hit dozens of times a day | Even 200ms creates friction at that frequency | MEDIUM |
| Staggered dropdown or menu items | Feels cool the first time and slows every use after | MEDIUM |
| An animation whose only justification is "delight" on a daily-use surface | The delight fades and becomes a daily annoyance | MEDIUM |

**Every animation needs a purpose you can state in one sentence:** feedback, spatial consistency, state indication, preventing a jarring change, explanation, or, on rarely-seen surfaces only, delight. If everything animates, nothing stands out. The strongest fix is often to delete the animation.

Marketing pages get more freedom: viewed less often, mostly non-interactive. Long durations, one-shot intros and easter eggs are legitimate there and not in the product.

---

## 2. Easing & duration

Easing is the single biggest factor in whether an animation feels right.

| Situation | Curve |
| --- | --- |
| Sonner-style toast entering or exiting | `ease` |
| Entering or exiting the screen | `ease-out` |
| Moving or morphing while already on screen | `ease-in-out` |
| Hover, color, background, opacity | `ease` |
| Constant motion: marquee, spinner, timer, hold-to-delete, 3D rotation | `linear` |
| Default | `ease-out` |

| Signal | Why | Severity |
| --- | --- | --- |
| `ease-in` on any UI interaction | Starts slow, delaying the exact moment the user is watching, then accelerates into the stop, the opposite of how things settle | HIGH |
| `linear` on anything that isn't constant motion | Nothing in the world moves at a constant speed; it reads as robotic | HIGH |
| `transition: all`, or a transition with no property named (`transition: 400ms ease`) | Both mean `all`: it animates properties you never intended, off the GPU | HIGH |
| A built-in named curve on a deliberate animation | Too weak, so motion feels flat. Treat the names as *categories*, then pick a real cubic-bezier | MEDIUM |
| UI duration over 300ms with no stated reason | Product UI stays under 300ms unless justified by size, travel distance, or a very steep curve | MEDIUM |
| Enter and exit given identical durations | The user has already decided to dismiss; exits are shorter and often simpler (enter 250ms, exit 200ms) | MEDIUM |
| A full-screen or large-travel element given a short duration | Duration scales with distance and size: a truck stops slower than a bicycle | MEDIUM |
| A symmetric `ease-in-out` on something the user just tapped | The slow start reads as lag between tap and response | MEDIUM |
| Tooltip delay and animation on every tooltip in a toolbar | After the first one is open, the rest should be instant | LOW |

**Curves worth citing**

```css
--ease-out:          cubic-bezier(0.23, 1, 0.32, 1);        /* strong ease-out for UI */
--ease-in-out:       cubic-bezier(0.77, 0, 0.175, 1);       /* strong ease-in-out for on-screen movement */
--ease-drawer:       cubic-bezier(0.32, 0.72, 0, 1);        /* iOS sheet (Ionic, Vaul): extremely steep start */

--ease-out-quad:     cubic-bezier(0.25, 0.46, 0.45, 0.94);  /* gentler: button press */
--ease-out-expo:     cubic-bezier(0.19, 1, 0.22, 1);        /* stronger still: card hover, text reveal */
--ease-height:       cubic-bezier(0.25, 1, 0.5, 1);         /* snappy height change */
--ease-in-out-cubic: cubic-bezier(0.645, 0.045, 0.355, 1);  /* gentler on-screen back and forth */
--ease-in-out-circ:  cubic-bezier(0.785, 0.135, 0.15, 0.86);
```

Find others at [easing.dev](https://easing.dev/) or [easings.co](https://easings.co/). Don't hand-roll one. When an animation feels flat, the curve is too weak, not the duration.

**Duration budget**

| Element | Duration |
| --- | --- |
| Button press | 100–160ms |
| Hover | 100–150ms (300ms feels swimmy) |
| Tooltip, small popover | 125–200ms |
| Dropdown, select | 150–250ms |
| Small floating drawer, wide menu resize | 200–270ms |
| Modal | 200–300ms (a 500ms dialog is too slow) |
| Drawer, sheet | 200–300ms; 500ms only full-width, on a curve as steep as `--ease-drawer` |
| Toast | 400ms `ease`, Sonner's values. 200–250ms when it confirms something people do many times a day, like saving |
| Big element crossing the screen | Up to about 1s |
| Marketing | Freer |

**Duration and easing are inseparable.** A 500ms sheet doesn't feel slow because its curve front-loads the movement. A weak curve must be shorter. Choose the easing first, then tune the duration to it. Too fast is as bad as too slow. When the size of the change varies, duration should scale with it (the adaptive recipe is in framer-motion.md).

---

## 3. Physicality & origin

| Signal | Fix | Severity |
| --- | --- | --- |
| Entrance from `scale(0)` | `scale(0.9–0.97)` + `opacity: 0`; the bigger the element, the closer to 1 (a nav menu uses `0.98`). Nothing appears from nothing. Then check the closed state in category 6 | HIGH |
| `transform-origin: center` (the default) on a trigger-anchored popover, dropdown or tooltip | `var(--transform-origin)` (Base UI) or `var(--radix-dropdown-menu-content-transform-origin)` (Radix). It should come *from the button*. **Modals are exempt** | MEDIUM |
| Hover with nothing on `:active` | `transform: scale(0.97)` on `:active`, `transition: transform 160ms var(--ease-out)`. Hover with no press response feels dead | MEDIUM |
| `scale(0.9)` or lower on press | `scale(0.97)`. Press feedback is **felt, not seen** | MEDIUM |
| `hover:scale-105` or any hover scale above about 2% | `scale(1.02)`. 5% inflates the card like a balloon; only very tiny elements justify more | MEDIUM |
| `translateY` hover applied to the hover target itself | Move it to a child. The element lifts out from under the cursor, hover ends, it drops back, and it flickers in a loop | MEDIUM |
| A viewport-fixed child that scrolls with the page after an entrance | A transform left on its wrapper by `forwards` or `both`, even `translateY(0)`. Use a `from` keyframe with `backwards`, and keep the child outside the wrapper if it must stay fixed during the animation too | MEDIUM |
| Hardcoded pixel translate on a variable-height element | `translateY(100%)` always moves by the element's own height | LOW |

---

## 4. Interruptibility & springs

CSS **transitions** and **springs** retarget from their current value mid-flight. `@keyframes` restart from zero.

**Name the element that gets interrupted before you report this.** The same element has to change target while it's still moving: a menu toggled twice, a toast dismissed or swiped before it settles, older toasts moving up to make room for a new one. A new toast is a new element, so a burst doesn't restart the ones already on screen, and a one-shot keyframe entrance on something that never changes course is fine. When the problem is too many arriving at once, the fix is less travel, less time, or grouping them.

| Signal | Why | Severity |
| --- | --- | --- |
| `@keyframes` on a toggle, accordion, drawer, or anything else that changes course while it's playing | It jumps. In Sonner's early version, a second toast made the first one jump to its new position | HIGH |
| A drag that only dismisses past a distance | Dismiss on speed too: the last move toward the way out faster than about `0.11px/ms` for a toast, `0.5px/ms` for a sheet. A flick back cancels, even past the threshold | MEDIUM |
| A hard stop at a drag boundary | Damp with rising friction instead | MEDIUM |
| A drag with no pointer capture, or that accepts a second finger | Capture once the drag starts, and ignore extra touch points, or the element jumps | MEDIUM |
| A spring driving something that must track a gesture 1:1 | A spring lags the finger. Use a raw motion value (`useMotionValue`) for tracking and `useSpring` for everything that only follows loosely | MEDIUM |
| Symmetric timing on a press-and-release or a hold | Slow where the user decides, fast where the system responds | MEDIUM |
| Bounce on a press-to-close, a dashboard, or anything serious | **Default to zero.** A slight bounce is earned at the end of a *drag*, because a drag applies force | MEDIUM |

```css
.overlay { transition: clip-path 200ms var(--ease-out); }            /* release: fast */
.button[data-holding] .overlay { transition: clip-path 2s linear; }  /* press: slow, deliberate */
```

```js
{ type: "spring", duration: 0.3, bounce: 0 }              // UI text and state swaps
{ type: "spring", duration: 0.5, bounce: 0.2 }            // end of a drag, playful moments
{ type: "spring", mass: 1, stiffness: 100, damping: 10 }  // physics form, more control
```

Keep intentional bounce at 0.1–0.3. It scales inversely with size: smaller elements need more of it to read the same. A spring that feels weird usually needs more `damping`. Real springs are impossible in pure CSS; `linear()` only approximates one.

For an enter transition with no `mounted` state and no `useEffect`, use `@starting-style`.

---

## 5. Performance

Every frame has to land inside about 16.7ms at 60Hz. `transform` and `opacity` touch only Composite; `width`, `height`, `margin`, `padding`, `top` and `left` trigger Layout, Paint and Composite.

Three documented exceptions: `clip-path`, a measured height on accordions, and a crossfade's `filter: blur()` under 20px.

| Signal | Fix | Severity |
| --- | --- | --- |
| Animating layout properties | `transform` / `opacity`: `scale` instead of `padding`, `translate` instead of `margin`. `position: absolute` with very few children may get away with it | HIGH |
| A CSS variable on a parent driving children's transforms, updated per frame | Set `transform` directly on the element. The variable is inherited, so each change recalculates styles for every descendant. It made Vaul's drag lag past about 20 list items | HIGH |
| Motion's `x` / `y` / `scale` shorthands on a busy page, on `motion` before 14.2 | Upgrade to 14.2 or later, where they're hardware-accelerated, or animate the full string: `animate={{ transform: "translateX(100px)" }}`. Check the installed version before reporting this | MEDIUM |
| Layout animations (`layout`, `layoutId`) or rAF-driven motion during heavy work | They run on the main thread in every version. Move to CSS or WAAPI, which stay smooth however busy it is. Vercel's tab highlight was fixed exactly this way | MEDIUM |
| Animating through React state at 60fps | Update the style or a motion value directly | MEDIUM |
| Animated `blur()` above about 20px | Blur gets laggy fast, especially in Safari | MEDIUM |
| A 1px shift at the start or end of a transform animation | `will-change: transform`: the browser is handing the animation between CPU and GPU | LOW |

`will-change` is a fix for observed jank, not a default. [PERFORMANCE.md](PERFORMANCE.md) is the full version of this category.

---

## 6. Accessibility

Ship every animation as two variants: one for `no-preference` and one for `reduce`.

| Signal | Fix | Severity |
| --- | --- | --- |
| An invisible closed element that still takes clicks or focus | `opacity: 0` hides it from the eye only, and at `scale(0.95)` it covers the page at almost full size. Add `visibility: hidden` to the closed state and `visibility` to the transition: it flips at the end of the exit, so the fade still shows. `pointer-events: none` alone leaves it in the tab order | HIGH |
| Movement with no `prefers-reduced-motion` handling | Under `reduce`, keep `opacity` / `color` and make sure nothing moves. **Gentler, not zero** | MEDIUM |
| A reduced-motion rule that loses | Match the specificity of the start and end states (`.popover[data-starting-style]`, not `.popover`). If it changes `transition-property`, restate the whole `transition`, because a shorter list shifts which duration belongs to which property | MEDIUM |
| A decorative loop (marquee, pulsing accent) still running under `reduce` | Stop it. Shortening an infinite animation only makes it run faster. Pause on a representative frame (`animation-play-state: paused` with a negative `animation-delay`) rather than frame 0 | MEDIUM |
| Autoplaying animation, GIF or video with no reduced-motion path | Disable autoplay; use a `<picture>` static fallback, or give the video controls | MEDIUM |
| Ungated `:hover` motion | `@media (hover: hover) and (pointer: fine)`. Tapping a touch device fires the hover state. Tailwind v4's `hover:` is already gated | MEDIUM |
| Hover and click that fire together on touch, where hover reveals something | Detect `pointer: coarse` and use two taps: the first is the hover, the second the click | MEDIUM |
| An interactive element smaller than 44×44px | A `::before` hitbox of at least 44px, without changing layout | MEDIUM |
| An essential explanatory animation under `reduce` | Jump between its key frames instead of tweening, so the meaning survives | MEDIUM |
| `scroll-behavior: smooth` applied unconditionally | Wrap it in `@media (prefers-reduced-motion: no-preference)` | LOW |

In Motion, `useReducedMotion()` branches values and `<MotionConfig reducedMotion="user">` covers a whole app. The default is `never`, so it has to be set.

---

## 7. Cohesion, hierarchy & spatial consistency

| Signal | Fix | Severity |
| --- | --- | --- |
| Sub-animations of one component with unrelated durations and curves | Unify them so it reads as a single entity. The Family Drawer overrides Vaul's 500ms to 200ms so opening and height changes feel like one thing | MEDIUM |
| Something that slides in from a direction and fades out | Exit direction matches entry. That's what makes swipe-to-dismiss feel intuitive | MEDIUM |
| Back and Next animating the same direction | Forward is left, back is right | MEDIUM |
| A thumbnail that vanishes while a full-screen version fades in | Expand it from where it sits, so the eye never loses it | MEDIUM |
| A parent entrance *plus* staggered children | **One entrance per container.** Slide the panel in with content already there | MEDIUM |
| Five hand-typed cubic-beziers that almost match | Consolidate into shared tokens | MEDIUM |
| Digits that change width as they update | `font-variant-numeric: tabular-nums` | MEDIUM |
| Everything in a group entering at once, or more than about 80ms apart | 30–80ms between items. Stagger is decorative, so it must never block interaction | LOW |
| Uniform stagger: identical delay, distance and easing per item | Vary by importance. The most important element leads; the least important can just fade | LOW |
| A full `translateX(100%)` slide inside a small container | Crossfade with an 8px shift, opacity, and a light blur | LOW |
| A crossfade that reads as two distinct objects however you tune it | About 2px of `filter: blur()` during the transition blends them into one | LOW |
| Motion that fights the brand | Match personality: Vercel's product motion is very fast or absent, Sonner is slower because elegance mattered more | LOW |

For group entrances, follow `../emil-choreograph/SKILL.md`.

---

## 8. Missed opportunities

Additive, not corrective. Report these separately so they don't compete with regressions, **at most 4**, grounded in seams you saw. Each must still pass the frequency and purpose tests in category 1. [FIND.md](FIND.md) is the full version of this category.

- A pressable element with a hover state and nothing on `:active`.
- A toast, dialog, popover or drawer that appears instantly, where a sudden appearance feels off.
- A deliberate state swap (a form becoming a success state) where morphing makes the two states read as one object.
- A view that opens from a card but cross-fades in full-screen instead of expanding from it.
- Height that jumps between steps of a multi-step flow.
- A destructive confirm that fires instantly, where a hold gives the user their time back.
- On marketing pages only: scroll-triggered `clip-path` reveals, a hero whose varied timing lets the eye read in order, or an explanatory animation replacing a static asset.

---

## Exempt: don't file these

A false flag teaches the author to ignore the real ones.

- `transform-origin: center` on a modal.
- `linear` on a marquee, spinner, timer, hold-to-delete or 3D rotation.
- A built-in `ease` on a hover, color, background or opacity change, or on a Sonner-style toast at 400ms.
- The fast `ease-out` snap-back on the release of a hold. It's the correct half of asymmetric timing.
- A 500ms full-width sheet on a curve as steep as `cubic-bezier(0.32, 0.72, 0, 1)`.
- Long durations and one-shot intro animations on marketing pages.
- `@keyframes` on a loop, or on anything that never changes course mid-flight.
- Tailwind v4 `hover:` classes with no hover media query. The variant already includes it.
- Motion `x`/`y`/`scale` on `motion` 14.2 or later.
- Bounce or timing that the codebase documents as a deliberate choice.

---

## When feel is uncertain

Recommend one of these instead of guessing:

- **Slow motion.** Raise the duration 2–5× or use the DevTools animation inspector. Check that colors crossfade cleanly, easing doesn't stop abruptly, the origin is right, and coordinated properties stay in sync.
- **Frame by frame**, in Chrome's Animations panel, to see timing drift between properties.
- **A real device** for drawers and swipes: open the dev server by IP and use Safari's remote devtools.
- **Fresh eyes the next day.** Sonner's transitions were replayed and tweaked daily for days before release.
