# Aven UI design philosophy

## Overview

Aven gives people a quiet place to browse and a dependable place to organize their work. The page gets the most space. The sidebar keeps the active Space, pins, and open tabs easy to find. The command bar lets someone act quickly without losing their place. The interface should feel composed at rest and precise in motion.

Preserve the meaning of an interaction across platforms. A tab move should have the same destination, confirmation rules, and outcome on macOS, Windows, and Linux. Each platform supplies its own window controls, menus, input conventions, materials, and accessibility integration. The shared browser core owns decisions and durable state. The UI renders them, handles local input, and animates the result.

Read [Current UI behavior](docs/UI_BEHAVIOR.md) for shipped behavior and implementation values. That reference records how the present client works. This document describes the choices to carry forward. Use Aven's own components, artwork, copy, and written requirements when making those choices. Follow the independent implementation and provenance policy in [AGENTS.md](AGENTS.md).

## Colors

Use an adaptive neutral base for browser controls and working surfaces. Light and dark appearances each need clear boundaries between content, labels, controls, and selection. Start with platform colors for text, controls, and focus. Verify contrast over the strongest available Space tint, a translucent background, and the opaque fallback. Build meaningful states from labels, icons, and shape as well as color.

Use Space color for orientation. Apply it to the window's material and a few local accents, while keeping the website and selected item legible. A gradient may express the Space's identity without changing which elements look actionable. Keep destructive actions, warnings, connection identity, private browsing, and progress visually distinct from Space decoration. The user should be able to identify the active Space and the state of an action under either appearance.

Use native translucency where the platform and compositor support it. Supply an opaque surface with equivalent hierarchy for reduced transparency, unsupported compositors, and user preferences. Treat grain and decorative gradients as surface treatments. Give text, menus, and browser prompts predictable contrast across every treatment.

## Typography

Use the platform's system typeface and native text editing. Establish hierarchy with weight, placement, and spacing. Let tab and Space names truncate consistently in tight layouts. Preserve the full accessible name and expose important details through a tooltip, menu, or focused view. Give origins, destinations, paths, and progress values enough room to remain unambiguous. Let writing direction, language, and input composition follow the platform.

Use short action labels that describe the outcome. Name the object when a command is destructive or could apply to multiple tabs, Spaces, or profiles. Give a disabled action a clear status or explanation when the reason matters. Keep ordinary feedback brief and leave keyboard focus where the user was working.

## Layout

Give browsing content first claim on the window. Keep navigation, address entry, and tab organization close together. Preserve a predictable visual order through Essentials, pins and folders, open tabs, media, and Space controls. Reserve room for controls that appear on hover so the surrounding content stays steady. When the selected item is offscreen or inside a collapsed group, give the user a clear way back to it.

On desktop clients with a custom title bar, extend it across the sidebar and page of the regular browser window. Keep the Aven logo button and sidebar toggle at the left edge regardless of the sidebar position. Anchor the app menu to the logo button and follow the toggle with navigation controls. Center the address and search field in the available space between navigation and the operating system's caption controls at the right edge. Let the field shrink as the window narrows while preserving access to navigation, editing, and window actions. Restrict window dragging to inactive gaps. Give the controls accessible names, visible focus, and a predictable keyboard order. Keep the macOS title and window controls under the platform's own layout rules.

Treat overlays as temporary context. A hidden sidebar can appear over the page without forcing it to relayout. A library can temporarily take over the content area while preserving the browsing session. A command bar should hold its input and list in place as results change. When a panel closes, return to the same useful place in the browsing hierarchy.

Adapt to resize, full screen, mixed display scales, text scaling, and platform window rules. Keep related controls aligned and the focused pane easy to locate. Use platform window controls and the current desktop's placement conventions. Document capability-dependent behavior, such as global shortcuts or window-edge tracking, alongside the fallback on each client.

## Elevation & Depth

Use depth to explain which surface is active. The page and sidebar form the working layer. Anchored controls open near the triggering element. A modal decision has a clear owner and limits interaction with its parent. A toast confirms an outcome without creating a new task. Use the smallest surface that can show the information and controls the user needs.

Keep popovers in view, flip their placement when there is insufficient room, and keep their relationship to the anchor apparent. A click that dismisses a click-open surface should leave the underlying page untouched. Release pointer and accessibility capture when a surface is no longer active. Restore focus to a useful control or the original page. Preserve a readable light and dark treatment when shadows and blur are unavailable.

## Shapes

Use a small set of corner roles for dense rows, control surfaces, cards, and windows. Group adjoining controls with shared edges so their relationship reads at a glance. Draw selected, hovered, pressed, focused, and disabled states consistently. A selected tab stays visually steady as the pointer crosses it. Reserve pill shapes for compact labels, short controls, and statuses that benefit from that distinction.

Use familiar, platform-appropriate icons for native commands and Aven artwork for Aven identity. Keep icon-only actions named for assistive technology and discoverable through a tooltip or menu. Add a menu indicator where it helps predict the result. Preserve Aven's clean icon-only treatment for compact menus where the action is already clear.

## Components

- **Sidebar and tab rows.** Make the selected Space, selected tab, and focused pane distinct. Keep stable identity through reorder and movement between groups. During a drag, keep the grabbed item under the pointer and show the proposed outcome before committing. Provide keyboard or menu routes to the same commands.
- **Command bar and editors.** Put focus directly in the input when opened. Keep typing responsive as data arrives. Native editing and IME composition get priority for text input. Preserve selection predictably when results change. Enter commits the current choice, and the platform's dismissal command backs out of the current layer. Follow the same rules for inline rename and other local editors.
- **Live content and previews.** Keep the original page mounted when entering a temporary presentation where the same session will resume. When a preview becomes the active tab in the same profile, carry its live identity where the engine supports it. Clearly show the relevant origin and profile. Use the existing browser confirmation rules when a move requires unloading or reopening a page.
- **Settings and onboarding.** Organize controls by the decision the user is making. Show the active profile where settings are scoped. Expose loading, empty, unavailable, managed, and error states where applicable. Let people skip onboarding and decline import, default-browser registration, or other optional actions. Ask before importing sensitive data or replacing a workspace and show a clear result afterward.
- **Feedback and trust.** Keep short success confirmations nonmodal. Put actionable errors near the control that can resolve them. Identify the requesting origin for browser permissions, credentials, and security decisions. Make cancellation or rejection as clear as acceptance. Keep private browsing visibly distinct and honor its state boundaries.

### Motion and interaction

Use motion to explain location, grouping, progress, or a change of focus. An anchored surface should enter from its context. A Space slide should show which direction the user moved. Rows should make room for the item being dragged. Use quieter motion for repeated actions and keep exit transitions brief. Every animation needs a clear start and end state, including when the user clicks again, changes targets, presses Escape, or closes the window midway through it.

Provide a reduced-motion path for every nonessential slide, scale, spring, or looping effect. Use a fade or an immediate state change with equivalent focus and feedback. Keep functional progress visible when decorative motion stops. Animation timing, pointer tracking, and native view lifetime stay in the UI client. The shared core receives semantic intents and owns the eventual outcome. Prefer the platform compositor for transforms and fades, preserve smooth live-page resizing, and measure performance on the actual client before committing to an effect.

## Design review

For each changed surface, verify its primary action, cancellation, keyboard and pointer paths, assistive technology labels and focus, and a small window where relevant. Review light, dark, private, and reduced-motion or reduced-transparency states when the surface participates in them. For live content, check that input and accessibility reach the intended surface and that closing or switching modes preserves the expected page and profile.

Record shipped behavior and platform differences in [Current UI behavior](docs/UI_BEHAVIOR.md). Use the existing interaction and signed-browser end-to-end tests to protect the behavior. Document a change to these design principles here when it is an intentional product decision. Review measurements and screenshots as evidence of the current implementation under the provenance policy.
