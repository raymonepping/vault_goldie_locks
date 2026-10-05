# Design system — Daylight Glass

The visual language of Goldie Locks. It is vault_reference's portal design
(written down for secret_rotation, which took it from the Durin console),
applied here to a front end without a framework: one HTML file, one
stylesheet, `app.js` for behaviour and `shell.js` for the narrow-screen rail.
Everything needed to build a screen in this style is in this file and in
`app/frontend/styles.css`.

Source of truth for values: the `:root` block at the top of
`app/frontend/styles.css`. Where this file and the CSS disagree, the CSS
shipped; fix this file.

## Direction

**Daylight office glazing.** A pale mineral ground with a thin aluminium
mullion every 180px, frosted white panes with a hairline edge and a soft
shadow, graphite ink. A presenter walks an audience through a migration on a
laptop, so the question "which Vault holds this lock right now?" must be
answerable at a glance from two metres away.

Three rules carry the whole system:

1. **Colour means state.** A coloured thing on screen is a claim about Vault,
   PostgreSQL or a migration gate. Nothing is coloured for decoration or
   brand — not even the title.
2. **Machines speak mono.** Anything Vault, PostgreSQL or AirLock produced
   (paths, envelopes, run ids, usernames, key versions) is set in JetBrains
   Mono. People speak Hanken Grotesk.
3. **Vault's answer, verbatim.** Next to every human sentence about a result
   sits what the system actually said: the status line in the top bar carries
   the backend's error text unchanged.

## Colour

### Ground, structure, ink

| Token | Value | Use |
| --- | --- | --- |
| `--vr-ground` | `#e9eef3` | The building behind the glass. Page background base. |
| `--vr-mullion` | `#aeb9c6` | Frame lines, idle trace, scrollbars. Decorative, never text. |
| `--vr-ink` | `#0f1a2a` | Text, primary button, current rail item. |
| `--vr-ink-2` | `#3e4c5f` | Secondary text, ledes. |
| `--vr-ink-3` | `#526073` | Labels, meta, timestamps, idle state. AA on every ground used here. |
| `--vr-line` | `rgb(15 26 42 / .11)` | Hairlines between and around panes. |
| `--vr-pane` | `rgb(255 255 255 / .62)` | Frosted pane. |
| `--vr-pane-strong` | `rgb(255 255 255 / .82)` | Rail, top bar, footer: the frame, not objects in it. |
| `--vr-well` | `rgb(15 26 42 / .045)` | Inset areas: code, key/value cells, AirLock panels, cutover lanes. |

### State

| Token | Value | Soft fill | Means |
| --- | --- | --- | --- |
| `--vr-ok` | `#0f766e` teal | `--vr-ok-soft` `#ccfbf1` | Healthy, ready, verified, a step complete. |
| `--vr-denied` | `#c81e1e` red | `--vr-denied-soft` `#fee2e2` | Refused, unavailable, retired, a destructive action (retire, deactivate, delete). |
| `--vr-warn` | `#b45309` amber | `--vr-warn-soft` `#fef3c7` | Attention: a gate waiting on the operator (select the proof), something moving. |
| `--vr-authority` | `#0369a1` azure | `--vr-authority-soft` `#e0f2fe` | Identity and authority: which Vault holds a lock, which namespace, which AppRole. Also the focus ring. |
| `--vr-cipher` | `#6d28d9` violet | `--vr-cipher-soft` `#ede9fe` | Key material: ciphertext envelopes, Transit key names, AirLock run ids, proof paths. |

**One meaning per hue.** Never reuse a state colour for chrome. An accent is
not a state: the "current" rail item is ink, not a colour. Every state colour
is also named in text (a pill label, a legend entry), so no state depends on
colour alone.

### State map (this app)

| What | Tone | Where |
| --- | --- | --- |
| A Vault, namespace, AppRole, or "which Vault holds this lock" | authority | trust nodes, lock cards' *Authority*, AirLock identities, active trust plane |
| Ciphertext, Transit key, run id, proof path, revoked identity | cipher | records' envelope line, `#transit-key`, proof facts, mapping paths |
| Cutover step done; Enterprise READY; proof VERIFIED; selected proof | ok | `li.complete`, trust-node pill, `.proof-status.verified`, `.proof-select.selected` |
| A gate waiting on the operator | warn | `li.needs-confirmation`, `.proof-select.attention`, `.needs-selection` |
| Enterprise unavailable; retire / deactivate / delete; a failed call | denied | `.trust-node-top strong.bad`, `button.danger`, `button.delete`, `#message.bad` |
| Pending / blocked / idle | ink-3 | cutover pills before they apply, empty tables |

The current rail item is **ink**, not a colour: it is where you are, not a
state.

## Type

| Role | Class | Size / weight | Use |
| --- | --- | --- | --- |
| page | `.hero h1`, `.view-heading h2` | 1.75rem / 700, -0.022em | One per screen. |
| section | pane `h2` / `h3` | 1.08rem / 700 | Pane titles. |
| eyebrow | `.eyebrow` | 0.8rem / 700, uppercase, 0.07em | Above a title: what kind of thing this is ("Static KV transfer boundary"). |
| body / thesis | `.thesis`, pane paragraphs | 1rem / 400, lh 1.55, max 68ch | Explanations. |
| label | `dt`, `label` | 0.8rem / 600, ink-3 | Key/value keys, field labels. |
| meta | `small`, `.airlock-caption` | 0.8–0.85rem / 400, ink-3 | Timestamps, captions. |
| mono | `.mono` | 0.82rem JetBrains Mono | Machine output. |

Root size is **15px**. The floor for any text is **0.8rem (12px)**. Numbers
that change (counters, clocks, record counts) use `font-variant-numeric: tabular-nums`
(`.tabular`) so they do not jitter.

Both families are variable fonts, self-hosted from
`app/frontend/fonts/` under the SIL Open Font License (licence files
alongside). The page makes no request to another origin; the
Content-Security-Policy enforces it.

## Space and shape

| Token | Value | Use |
| --- | --- | --- |
| `--vr-radius-pane` | 14px | Panes. |
| `--vr-radius-control` | 9px | Buttons, wells, fields, key/value rows. |
| pill | 999px | Status pills, legend dots, toggles. |
| gutter | 16px phone, 32px desktop | Page padding. |
| stack | 20px | Gap between panes. |
| pane padding | 20px (24px ≥ 1024px) | Inside panes. |

The rail, top bar and footer are square: they are the building, not objects
in it.

## Depth and motion

Depth comes from glass, not stacked shadows: pane = translucent white,
`backdrop-filter: blur(22px) saturate(150%)`, a 1px white inset highlight,
a hairline, and one soft offset shadow (`--vr-shadow`).

Motion is short and means something: a state change (`200ms`, ease
`cubic-bezier(.16,1,.3,1)`), the live pulse next to the active trust plane. No
ambient animation that does not report state. `prefers-reduced-motion`
reduces every transition and animation to an instant.

## Shell

- **Rail** (left, 15.5rem, `pane-strong`): brand (a padlock, ink), group
  *Workspace* (Overview, Three locks, Protected records, Activity, Migration —
  these links live in `nav.site-nav`, which `app.js` uses for routing), group
  *Vault* (both Vault UIs, external), and the colour legend in the rail foot.
  Below 1024px the rail is a sheet opened from the top bar's menu button, over
  a scrim (`shell.js`; Escape closes it).
- **Top bar** (sticky, `pane`): title, and under it the live status line
  (`#message`, good/bad). Right: phase and the trust plane that currently
  holds application authority.
- **Main**: a 12-column grid, max 92rem. `body[data-view]` (set by `app.js`
  from the URL hash) decides which sections a focused view shows.
- **Footer** (in flow, never fixed): signature, four words, request counters.

## Components

| Component | Class | Use |
| --- | --- | --- |
| Pane | `.migration-panel`, `.lock-card`, `.panel`, `.view-heading`, telemetry tiles | Every grouped box. Glass. |
| Well | `.trust-node`, `.airlock-*-panel`, `.workflow-lane`, `.item`, key/value cells | Inset areas inside a pane. |
| Page head | `.hero` | Eyebrow, title, thesis, live controls. Once per screen. |
| Button | `button` (ink), `.quiet` (glass), `.danger` / `.delete` (red), `.compact` | Default = the expected next step. Destructive actions are always visibly different. Disabled = 45% opacity. |
| Pill | `.cutover-steps em`, `.trust-node-top strong`, `.proof-status`, `.badge`, `.safe`, `.workflow-badge`, `.count` | A state, in words, uppercase, tinted by `--tone`. |
| Cutover step | `.cutover-steps li` | Number, text, state pill, action. `.complete` → ok, `.needs-confirmation` → warn rule on the left. |
| Trust node | `.trust-node` | One Vault: authority rule on top, its state pill, key/values. |
| AirLock pipeline | `.airlock-identity` | One identity each (reader, writer, verifier, attestor): number, name in authority, scope. |
| Table | `.airlock-table` in `.airlock-table-wrap` | Value-free evidence. Paths in mono cipher. Scrolls inside its wrap, never the page. |
| Timeline | `.activity` | Newest first; dot + words. `app.js` levels: `success` ok, `warning` warn, `bad` denied, `normal` ink-3. |
| Legend | `.legend` | Every state colour named once, in the rail foot. |
| Signature | `.sig-name` | Author name in the footer; a light sweeps across on hover/focus. |

## Accessibility

- Text and controls meet WCAG AA on the ground and on panes (`ink-3` is the
  lightest text colour; it passes on the darkest ground).
- Focus: 2px azure outline, 2px offset, on every interactive element.
- Status is never colour alone: pills carry a word, timeline items a level.
- Live regions: `#message` in the top bar is `role="status"`.
- Touch targets ≥ 2.4rem high.

## How to add a section

1. A `<section>` in `main` with an `id`; panes inside it. Add a rail link in
   `nav.site-nav` and a `viewCopy` entry in `app.js`; hide it from the other
   views with a `body[data-view=…]` rule.
2. Which Vault / role / namespace → authority. Ciphertext, keys, run ids →
   cipher (mono). Results → ok / denied. Gates waiting on a human → warn.
3. Map the section's statuses onto the state map above; add no new colours.
4. Show failures through `setMessage(error.message, "bad")`: the backend's
   text, unchanged.

## Lineage

`vault_reference/home/DESIGN.md` → `secret_rotation/DESIGN.md` → this file.
Same tokens, values and rules. Differences:

- No React: the primitives are CSS classes on the markup `app.js` already
  renders, so behaviour did not change when the theme did (every id, every
  state class `app.js` toggles, and the `body[data-view]` routing are kept).
- The old dark theme's gold accent is gone: gold was brand, and brand is not
  a state.
- A cutover-step row is this app's own component: the four-part row (number,
  text, state, action) with the warn rule for "select the proof first".
