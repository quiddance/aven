# Folio design

Folio is a quiet working surface inside Aven. Give the drawing the whole available pane below the document header. A new document opens on a dotted field with the tools ready. Use the same visual hierarchy for a Library pane, a tab, a split and an invited web session.

## Anatomy

- The header holds the editable title, local save or retry status, and the action to promote a Library document. Keep document actions separate from drawing actions. Show sharing state only when it exists.
- Center a single compact palette near the lower safe edge. Use a softly rounded neutral surface, a fine keyline and a shallow shadow so the palette remains readable above filled shapes. Respect platform contrast, transparency and text settings. Keep a clear perimeter so a stroke near the edge remains visible.
- Start with pointer and navigation, then text, a dedicated sticky note, media, shapes, drawing and lines. Follow with grid, fit, history and delete. Keep the order stable when selection changes. Dim unavailable commands in place. On a narrow surface wrap at whole tool boundaries, preserve order and leave room for the keyboard. Prefer a compact sheet or overflow at very small sizes.
- Reserve the accent fill for the current tool. Give persistent options such as snapping a secondary selected treatment. Mark groups with a small disclosure glyph. A click or tap uses the displayed action immediately. Remember each group’s last choice for the editor session, including after placing an object. Long press, secondary click and keyboard or accessibility menu actions open an anchored list with a check beside the displayed choice. Use an accessible native menu or touch sheet. Closing without choosing preserves the previous tool.
- Keep labels out of the canvas at rest. Name every control for assistive technology, show tooltips for pointers and expose keyboard focus. Use a short contextual prompt when a tool has no formatting controls. Keep save errors visible and actionable.

## Inline editing and formatting

Place text or a sticky note and start typing directly inside its bounds. Reenter through double-click, Return on a selected object or the equivalent touch action. Use the platform text client for selection, composition, clipboard, spelling and keyboard navigation. Keep one renderer responsible for the visible glyphs in both modes. Derive the caret, click targets and selection from that layout. Keep wrapping, baseline, weight and position stable through focus changes, including when rotated or zoomed. Grow the box to accommodate a larger font or explicit line breaks. Finishing an edit leaves the text on the canvas.

Place one contextual row directly above the tools. Keep the main palette stationary as the row changes. For touch layouts keep formatting reachable above the keyboard. Offer tool defaults or controls for the selected object. Apply character properties to a highlighted text range when present. Keep alignment and object appearance independent of the range. Tool choices apply to subsequent placements during this session. Selection changes apply to that object alone and travel with the document. Keep camera, caret, active input and tool defaults local.

Keep text inside a closed shape part of that shape. A single selection exposes its appearance. Double-click, Return or an equivalent touch action enters the same editor used for standalone text. Wrap within the shape’s interior. Offer top, middle and bottom alignment for the whole label alongside horizontal alignment. Use the same choices for sticky notes, which start at the top. Measure both axes relative to the shape so the text follows rotation. Preserve the shape’s dimensions through editing and font previews. Clip overflow inside its text area and retain the full string. Default to centered alignment and readable ink on both light and dark fills. Keep label and border colors independent.

- Text, sticky notes and shape labels share a font, size, paragraph alignment, text color and emphasis model. Keep bold, italic, underline and strikethrough independently selectable and visible alongside alignment. Show each active choice and keep the caret in place. Wrap related controls together when space is tight. Open a single list with each family set in its own typeface. Mark the current choice with a neutral surface, a high-contrast checkmark and an accessible selected state. Maintain legible selected text on paper and notes.
- Pair a list of common sizes with a focused custom size field. Preview valid input immediately, including keyboard adjustments. On pointer devices preview a size during hover and restore the typed or original size on leaving. Keep previews out of storage and history, preserve the text selection and commit one edit when the user chooses a size. Cancellation restores the original appearance.
- Freehand and arrows share stroke color, thickness and opacity controls. Show the stroke weight alongside its value.
- Offer sticky note paper as a fixed set of opaque pastels. Show each paper with its matching folded corner and mark the selection with a checkmark and outline. Keep paper independent of text color. On the canvas, give only the folded corner a slight lift. Taper the shadow to leave the opposite corner resting on the board. Tie its softness and offset to the visible fold. Size the corner fold in screen points like a stroke, reducing it on small notes to keep connection sockets on the sheet. Preview on hover where supported and commit only on selection.
- Shapes have independent border and fill colors and opacity. Put each opacity control with its color, include border thickness and offer a radius only for shapes with corners.
- Keep color editing in a single anchored panel or touch sheet. Show a shade field above a hue strip, with a checkered opacity strip for channels that support transparency. Pair precise hex input and percentage values with two rows of quick swatches. Use labeled controls and accessible values, a neutral selection ring and a high-contrast handle that stays visible at both extremes.
- Compare the original and current paint in a split sample. Selecting the sample restores the original. Preview on the canvas as the user adjusts color. Preserve hue through gray shades, keep each channel independent and commit a color and its opacity together as one undo step. For thickness, border width, corner radius and stroke opacity, place the label and a live numeric readout above one thin, neutral track. Leave out tick marks. Give the circular handle a contrasting edge and room at both ends. Keep the drag target larger than the visible track. Update the selected artwork, inspector sample and readout together as the value changes. Keep the popover and the pointer’s grip on the thumb stable. Commit once on release and discard canceled previews.
- Offer a system eyedropper where supported. Keep a short row of recent colors on the device, newest first. Reusing a color preserves the target opacity. Previews and cancellations do not populate recents.

## Media

Group file and provider link insertion under one button that repeats the last media action. Accept equivalent file and link drops where available. Make a local copy of an imported original and use an opaque reference in the drawing. Keep large files out of history. Use a poster for local files until the person presses Play. Keep playback in the drawing. Reserve a distinct drag area outside the player controls with a way to hide the player and open a linked source.

Recognize a pasted link locally and offer an optional title. Tell the person when the preview will connect. Display the service's own player for a visible linked card without autoplay. Keep the original provider in view and preserve the user's title. Avoid external requests while entering a link. Opening an existing document may contact a provider to display visible media. Do not upload local media or send the surrounding drawing.

Keep canvas pan and zoom gestures working over inline players, including when inertia moves a player under the pointer. Leave ordinary clicks and control drags with the player. Route the copy gesture to the canvas across the whole card. Use shared geometry to follow pan, zoom and active moves. Keep the player alive through unrelated selection changes. Scale the entire linked player with the canvas at every zoom level. Keep its page layout stable so a pinch preserves the position of controls relative to the card. Keep its internal layout large enough for the service controls. Fall back to the local poster when explicitly hidden or where an overlapping object must paint above a native player. Release players when their cards leave the viewport. Keep playback and visibility choices out of document history.

Media objects follow the paper, drawing order, selection, movement and undo rules. Put the selected media action above the tools. Give the image the largest area. Show the shaded crop mask and handles at rest, with a thirds grid during manipulation. Group visual framing presets and orientation controls together. Separate display size from crop and name both dimensions. Move these groups below the image on narrow touch surfaces. Offer free crop, presets, quarter turns, flip, exact display dimensions, ratio locking and reset. Preserve the original throughout. Cancel discards the draft and Done commits the whole edit together. Audio and video use player controls only.

## Connections

Offer Connect objects when at least two objects exist. Start from the selected object when possible. Otherwise ask for the first object, then the second. Keep the prompt beside the routing choice. Distinguish the source with a strong outline and the destination with a contrasting highlight and a preview of the proposed path. A missed click keeps the current step. Cancel without adding a line.

Show three reusable points per side. Use the painted edge of rounded shapes, ellipses and each sloping side of a diamond. For open ink, distribute twelve targets along the stroke. Picking a point fixes that end. Picking an object without a point chooses a facing side. No connection consumes a point.

Offer right angles with softly rounded turns and smooth cubic Bézier curves at creation and after selection. Rotate each attachment with its object. Keep a Bézier connection curved as its attachment rotates. Follow the outward direction of the painted edge. If a point faces away, follow the painted outline with a continuous curve. Match direction and curvature at automatic joins. Give long spans proportionally more room to turn at each attachment. Preserve the path through zoom. Keep right-angle runs aligned to the canvas axes and choose the exit direction from the rotated edge. Reuse a moved segment when it still fits. Otherwise route through the explicit waypoints and retain the original turns for a return to the previous orientation. Let short segments reduce the rounding so neighboring corners never overlap. Keep endpoint handles circular and manual bend handles square. Drag an endpoint to snap to a different point or another object. Slide a straight segment perpendicular to its direction without inserting points. Attached segments snap along the same side. A single straight segment can slide where both ends have matching positions. Double-click the line to add a manual bend. Drag a square to reposition it. Option-click a square or its rounded turn to remove the manual bend. Keep explicit add, remove and reset actions available alongside pointer gestures. A loose end returns to its original position on release. Route around the attached objects where possible. User-placed bends take precedence and remain in document coordinates.

Keep stroke color and opacity together. Offer weight, pattern and independent start and end decorations. A horizontal label floats over the path. A following label places shaped glyphs along it. Keep labels readable in both directions and let the person drag a label along the route. Keep editing handles clear of label text. Save the relative distance along the line so labels move with the connection.

## Shape transforms

Show eight squares at the corners and side midpoints of the selected shape or sticky note’s oriented frame. Leave room to move small shapes. Drag a square along local axes, with the opposite edge or corner fixed by default. Support preserving proportions, scaling around the center and combining both. On pointer platforms show a curved arrow just outside each corner for rotation. Keep the frame free of additional rotation controls. Snap to 15° steps on request.

Keep the shape’s outer contour fixed as border width changes. Paint the entire stroke inward. Rotate text, clipping and sockets with the shape. Let the native text client follow the same orientation. Preview from the initial geometry, keep modifier changes reversible and commit once on release.

Use screen points for stroke thickness, including live drawing and shape conversion. Zoom changes geometry and preserves the chosen visual width. Measure group bounds from the actual contours in the group’s axes, including the width of open strokes. Keep interaction controls and their hit areas legible at all zoom levels.

## Coordinates and input

Float a small navigation group at the upper trailing edge, separate from the drawing tools. Reuse their neutral material, rounded outline, contrast and transparency behavior. Keep zoom visible between the step controls. Offer natural size and Fit all from the readout. Center button-driven zoom in the working area. Keep a distinct recenter action that preserves magnification. Animate discrete navigation from the current frame to an exact destination. Keep the zoom anchor stationary. When the user clicks again, take another step from the requested level. Allow direct input to take over immediately. Skip animated travel for reduced motion and initial framing.

When every object leaves the working area, show a single clickable direction arrow near the edge, clear of the controls. Point toward real content even in the gap between distant objects. Return to that object at the current scale. Remove the arrow as soon as any object comes back into view. Leave empty documents free of guidance. Keep view state out of undo and saves.

The paper has a constant document-space lattice. Four neighboring dots bound one square cell. Panning moves the paper and artwork together. Zoom keeps the point beneath the gesture stationary. Thin the dots at distant zoom levels in powers of two, anchored at the document origin. The grid is visible by default. Snapping starts off and remains independent of object alignment. When enabled, snap placement and movement to the displayed lattice. Changing a view preference never rewrites existing artwork.

A click or tap places a default object. A drag sizes it in any direction. Show the tentative result during the gesture. Release commits one undoable edit. Cancellation leaves the document unchanged. Return to selection after a single insertion, except for unconverted freehand drawing, which stays armed for successive strokes. Keep the selection visible at every scale. A connector follows both objects, while an arrow is a free-standing mark.

Mouse and trackpad support temporary hand panning over artwork, precise scrolling and pointer-centered zoom. On touch, reserve two fingers for viewport changes and one finger or pen for the active tool. Pencil, mouse and keyboard should resolve to the same document commands. Never intercept typing or composition with canvas shortcuts. Keep all operations usable with reduced motion.

## Platform boundary

Aven owns files, tabs, splits, permissions and lifecycle. Rust owns geometry, hit testing, snapping, editing history, document contracts and scene construction. Native clients share Eidos controls and one Eidos Canvas drawing API. Eidos chooses the graphics backend for the supplied window. Keep the per-frame drawing path independent of control snapshots. A redraw should never rebuild a picker, interrupt typing or reopen a player.

Use the same scene for every native view and offscreen export. Keep document coordinates independent of screen density. Convert to physical pixels once at the surface. Use matching fonts, decoded image bytes, camera, color space and scale for visual comparisons. Compare the artwork without native controls or live provider content first. Check the controls separately for readable contrast, reachable actions, focus and narrow panes. Font substitution, IME, media playback and accessibility require host checks.

Web stays outside Eidos. The shared viewer uses Wasm and browser controls. It remains read-only and has no create or duplicate action.

**Implementation basis, 23 December 2026.** Nick requested shared native controls and hardware-accelerated canvas rendering with a Rust engine and independent web viewer. The local integration combines Aven `57afef48` and Folio `4d914074`, Aven Canvas `351a0fa` and Eidos `bf6fc4c`. See [native UI and porting notes](../tools/folio-eidos/README.md). On macOS the existing synthetic viewer fixture rendered byte-for-byte identical RGBA output to the previous native renderer at 50%, 100% and 150%. This comparison covers one scene on one Mac. Windows, Linux and mobile need their own checks.

This is a design direction. See [current behavior](UI_BEHAVIOR.md#local-folios-on-macos-development-candidate) for implementation and verification by platform. Based on the 20–21 December 2026 Aven Folio requirements, the Aven design guide and the local Eidos integration study at revision d4d8cc8.

## macOS visual review · 21 December 2026

Nick requested an interface and copy review after trying media in the local Folio preview. Impeccable's native review of Aven 7b959ee identified a crowded image control strip, poor identification of provider cards, early toolbar wrapping and repeated save labels. The picker already grouped the color, sampler and recents clearly. Keep that grouping.

### Public references

Reviewed the following user guides on 21 December 2026. These are behavioral observations from published documentation. No third-party application was inspected internally or tested live.

- [Freeform on Mac](https://support.apple.com/en-mk/guide/freeform/frfma66848a4/mac) presents formatting actions for selected media and supports dragging media onto a board.
- [Miro image tools](https://help.miro.com/hc/en-us/articles/16631693545490-Images-and-Icons) expose crop from the selected image and preserve access to the original.
- [Photos on Mac](https://support.apple.com/en-ca/guide/photos/pht13f0918f0/mac) groups preset proportions beside an adjustable frame and offers reset and completion.
- [Milanote links](https://help.milanote.com/en/articles/1722065-links) describe cards with retrieved previews. The first Folio version used a local poster until playback. The inline player revision below changes that behavior.

### Aven implementation and evidence

Aven's macOS host, Eidos toolbar, icon catalog, SwiftUI and AppKit supply the implementation. [FolioMediaCard](../platforms/macos/Sources/AvenUI/FolioMediaCard.swift) draws original line patterns and uses Aven’s catalog play icon. [FolioMediaPresentation](../platforms/macos/Sources/AvenUI/FolioMediaPresentation.swift) originally shared that view with [the texture renderer](../platforms/macos/Sources/AvenUI/FolioTextures.swift). [FolioImageEditor](../platforms/macos/Sources/AvenUI/FolioImageEditor.swift) groups framing and sizing. [FolioPane](../platforms/macos/Sources/AvenUI/FolioPane.swift) keeps persistent save status in the header.

Reviewed offscreen macOS captures from [FolioVisualTests](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift), the toolbar, formatting and picker tests. Aven Web’s generated fieldnotes-courtyard.webp served as a local photo fixture only. The first pass exposed uneven rotation controls, faint secondary text and a tight action row. The second pass showed aligned controls, clearer labels and side margins in the narrow layout. Checked the editor, empty and invalid link fields, video and music previews, and media selection across light and dark renders. A 480-point palette fits on one row. A 320-point palette keeps two rows of six. Native sheet transitions, focus, VoiceOver and live media playback still need interactive verification.

## Inline players · 21 December 2026

Nick requested inline video and listening plus built-in music previews on the canvas. The [macOS host](../platforms/macos/Sources/AvenUI/FolioInlinePlayers.swift) uses AppKit, AVKit, WebKit, Link Presentation, Aven’s existing icon catalog and the shared Aven Canvas 59bb3b4 media geometry. The previous insertion preview is now a service notice. The local poster remains available for hidden players.

Public sources consulted on 21 December 2026 include [Spotify embed sizing](https://developer.spotify.com/partner/documentation/embeds/tutorials/creating-an-embed) for compact and list layouts, [Apple Music marketing tools](https://artists.apple.com/support/1117-apple-music-marketing-tools) for provider previews, [Link Presentation](https://developer.apple.com/documentation/LinkPresentation/LPMetadataProvider) for the optional title and image, and [YouTube player requirements](https://developers.google.com/youtube/terms/required-minimum-functionality) for WebKit identification and player viewport size.

The opt-in macOS checks used public [Spotify](https://open.spotify.com/track/31f9rGz7b2rjAv7tg10iSp), [Apple Music](https://music.apple.com/us/song/1441164589) and [YouTube Music](https://music.youtube.com/watch?v=xUNqsfFUwhY) examples. The offscreen review found real track details and controls on Spotify and YouTube. Apple’s embed displayed a music-note placeholder in detached WebKit views for song and album formats. The native metadata request returned the song title and artwork. Navigation alone does not prove playback. Interactive streaming, system audio, signed-in states and regional availability remain unverified.

### Fitted canvas regression

On 21 December 2026 Nick reported that adding a Spotify track left a green placeholder. Aven 893b2628 skipped player mounting below 60% zoom. The isolated [fitted canvas test](../platforms/macos/Tests/AvenUITests/FolioInlinePlayerTests.swift) reproduced that result with synthetic geometry in a 480-point pane. The [native host](../platforms/macos/Sources/AvenUI/FolioInlinePlayers.swift) now uses AppKit frame and bounds scaling for the overview. Tested insertion, reopening and crossing the former cutoff in both directions. The opt-in checks now add links to fitted canvas sessions and use the normal player manager. Offscreen WebKit displayed Spotify and YouTube artwork and controls at the resulting 38% canvas zoom. Apple Music still returned a placeholder with native metadata available. No personal document content is included in the test.

### Spotify corners

Nick’s 21 December 2026 preview screenshot (codex-clipboard-79896eaf-034c-4af7-ba85-21f271858a7e.png) showed white wedges at the top of the player. Keep the title strip’s backing visible through the corners. [FolioInlinePlayers](../platforms/macos/Sources/AvenUI/FolioInlinePlayers.swift) uses the existing Aven card radius and AppKit layer clipping on Spotify alone. The [offscreen test](../platforms/macos/Tests/AvenUITests/FolioInlinePlayerTests.swift) composites a public Spotify WebKit snapshot inside the native layer and checks both joins. The change preserves card size, provider controls, hit testing, keyboard behavior and motion.

### Panning across players

On 21 December 2026 Nick reported that two-finger panning stopped as the pointer entered a Spotify preview. In Aven 1db3cea4 a [headless test](../platforms/macos/Tests/AvenUITests/FolioInlinePlayerTests.swift) reproduced the change in scroll target as an offscreen Spotify card moved beneath a stationary pointer. The [macOS canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) now routes scroll and magnification events over player descendants through its existing navigation handlers. Synthetic AppKit events cover movement across both edges, momentum, click targeting inside WebKit and unchanged drawing data. Physical trackpad input remains unverified.

### Formatting sliders

Nick’s 21 December 2026 feedback and screenshot (codex-clipboard-0cb93230-bab1-4f49-aa7d-aafe02fab0c7.png) showed the macOS stepped slider with a hard-to-see thumb on a dark popover. [FolioInspector](../platforms/macos/Sources/AvenUI/FolioInspector.swift) draws the shared measurement control in SwiftUI and exposes a native slider to accessibility clients. [Offscreen checks](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift) covered the four readouts in light and dark appearances, including both ends, and checked the mapping from pointer position to whole units. The color picker keeps its color and transparency strips.

Nick’s 21 December 2026 screenshot `codex-clipboard-4ee6528e-8d47-4a0e-809b-15915630fbdd.png` showed a rectangular blue focus ring around Thickness. Indicate slider focus on the thumb and keep the track clear. The macOS [measurement controls](../platforms/macos/Sources/AvenUI/FolioInspector.swift) and [color controls](../platforms/macos/Sources/AvenUI/FolioColorPicker.swift) disable the default SwiftUI focus effect and enlarge the focused thumb without animation. They retain keyboard and accessibility adjustment. Offscreen slider and [picker checks](../platforms/macos/Tests/AvenUITests/FolioColorTests.swift) cover layout in light and dark appearances. They do not exercise live popover focus.

### Pinching over a linked player

On 21 December 2026 Nick reported that pinching over Spotify also zoomed the preview. The [fitted canvas test](../platforms/macos/Tests/AvenUITests/FolioInlinePlayerTests.swift) reproduced a change in the card’s layout dimensions above 100% on Aven 833f17c5. The [macOS player host](../platforms/macos/Sources/AvenUI/FolioInlinePlayers.swift) uses AppKit frame and bounds scaling and disables WebKit gesture magnification. The macOS 26.5 SDK public WKWebView header informed this change. Older short cards retain their initial fit. The provider check covers page zoom, magnification, viewport size and on-canvas geometry at 38%, 100%, 110% and 200%. These checks simulate camera changes offscreen. Physical pinch input remains unverified.

### Connector verification

Nick’s 21 December 2026 request defined the picking sequence, three shared points per side, editable routing, label placement and styling. Aven 833f17c5 and Aven Canvas 59bb3b4 supplied the original selection and midpoint behavior. The [macOS controls](../platforms/macos/Sources/AvenUI/FolioConnections.swift) and [canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) use the [native bridge](../platforms/macos/Sources/CAvenFolio/Folio.h) and Aven Canvas b49b27e. Its render/src/routing.rs, links.rs and link_paint.rs implement socket projection, routing, editing and painting.

The offscreen Metal review used synthetic rectangles, an ellipse and a diamond with both route styles, a dashed stroke, arrows and both label orientations. It exposed a handle overlapping a label. The revised square clears the text. Light and dark [control captures](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift) showed an empty pattern menu and clipped actions at narrow widths. The final row names the pattern and wraps. [Event tests](../platforms/macos/Tests/AvenUITests/FolioConnectionTests.swift) simulate selection, drag, cancel, double-click and reopen. Physical input and VoiceOver remain unverified.

Nick’s 21 December 2026 screenshot `codex-clipboard-f2aa44e1-5ee1-4851-9443-3ee54a3bd17b.png` showed blue Path and Solid controls on the dark toolbar. Keep menu labels and chevrons neutral across appearances. The [connection toolbar](../platforms/macos/Sources/AvenUI/FolioConnections.swift) applies the primary color to these two native menus. [FolioVisualTests.testConnectionControls](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift) reproduced the blue tint before the fix and showed neutral text and chevrons in both layouts afterward. The offscreen captures cover light and dark appearances with a blue parent tint. They omit live backdrop compositing.

### Rounded connection turns

Nick’s 21 December 2026 follow-up requested rounded turns, direct segment dragging and separate insertion and removal gestures. The previous Aven 72a28eb6 and Aven Canvas b49b27e used drag to insert a point. [Canvas gestures](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) and [connection controls](../platforms/macos/Sources/AvenUI/FolioConnections.swift) now use Aven Canvas a89828f. The shared routing module uses a radius of up to 10 document units and limits each corner to 48% of the shorter adjacent segment. The offscreen Metal scene showed rounded joins and a centered horizontal label. Rust tests cover perpendicular motion at two zoom levels, stable vertex count, cancel, undo, reopening and corner removal. [macOS tests](../platforms/macos/Tests/AvenUITests/FolioConnectionTests.swift) simulate a straight span moving to paired sockets, double-click insertion and Option-click removal. Physical input remains unverified.

### Shape text verification

Nick’s 21 December 2026 request specified double-clicking a shape to type with the standalone Text controls. Aven 91acc65f supplied the existing native editor and formatting row. Aven Canvas 7504b5d adds shape text storage, sizing and rendering in render/src/{folio,style,macos}.rs. The [canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) switches the [inspector](../platforms/macos/Sources/AvenUI/FolioInspector.swift) while the [native editor](../platforms/macos/Sources/AvenUI/FolioInlineEditor.swift) is active.

[Headless formatting tests](../platforms/macos/Tests/AvenUITests/FolioFormattingTests.swift) cover simulated double-click, text entry, style changes, wrapping, zoom, automatic contrast, undo and reopening. The synthetic Metal capture showed centered labels on light and dark rectangles, ellipses and diamonds. Engine tests compare pixels before and after reopening and check that only the native client shows text during editing. Live focus, VoiceOver and input method behavior on shapes remain unverified.

On 21 December 2026 Nick reported that large type stretched shapes in Aven b262eb39 and Aven Canvas 7504b5d. Aven Canvas 8397923 limits automatic growth to standalone text and notes. The macOS text client clips to its scroll view. The headless formatting tests check fixed frames during a 96 pt preview, wrapping, committing and zooming. The engine tests verify stable connection paths and saved dimensions. An offscreen Metal capture and pixel checks confirm that oversized glyphs clip inside rectangles, ellipses and diamonds.

### Shape transform verification

Nick’s 21 December 2026 requests specified eight resize handles, Shift and Option behavior, rotation with 15° snapping and inside strokes. His follow-up chose corner hover for rotation. The [canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) and [inline editor](../platforms/macos/Sources/AvenUI/FolioInlineEditor.swift) extend Aven e3509a9a using the [native bridge](../platforms/macos/Sources/CAvenFolio/Folio.h) and public AppKit cursor and view APIs. Aven Canvas c7837b3 implements transforms, contours, history and rendering. The curved cursor artwork is original.

[Headless tests](../platforms/macos/Tests/AvenUITests/FolioTransformTests.swift) simulate mouse gestures, verify cancellation, saving, undo and reopening, and check the editor’s angle through pan and zoom. Review of the synthetic Metal scene showed inward borders, rotated text and a selection frame with eight squares. The cursor strip covers eight orientations. Rust tests cover corner and side picking, modifiers at different zooms, tiny selections, socket tracking and border pixels. Physical pointer feel and VoiceOver remain unverified.

## Toolbar and navigation verification

Nick’s 21 December 2026 request calls for direct tool selection, remembered icons, alternate choices on hold or secondary click, current zoom, zoom steps, fit, natural size, recentering and a directional return control. Aven a3b4019d opened grouped menus on primary click and reset the displayed icon after insertion. [FolioToolbar](../platforms/macos/Sources/AvenUI/FolioToolbar.swift) now uses the same grouped AppKit buttons in Eidos and SwiftUI. The [canvas session](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) holds tool choices and publishes camera changes separately to [FolioNavigation](../platforms/macos/Sources/AvenUI/FolioNavigation.swift). The controls use Aven’s existing icon paths and inspector plate. Aven Canvas e889770 supplies the camera math through the [native bridge](../platforms/macos/Sources/CAvenFolio/Folio.h).

[Headless toolbar tests](../platforms/macos/Tests/AvenUITests/FolioToolbarTests.swift) exercise simulated press, release, hold and drag cancellation, menu actions, independent palettes, changing availability, zoom, return, undo and resize. The engine test covers a gap between distant objects. The guide uses rotated object bounds and ignores connector segments. [Offscreen review](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift) in a narrow pane showed a misplaced zoom chevron and soft icons. Native menu disclosure and vector paths kept the final light and dark controls legible. Live menu tracking, VoiceOver and physical input remain unverified. The interactive controls are available on macOS only.

## Rotating connected shapes

Nick’s 21 December 2026 report and screenshot `codex-clipboard-90a7a65e-5955-4d7d-a43a-e57d3cec6bc5.png` showed a diagonal in an existing right-angle route after rotation. A synthetic regression on Aven Canvas e889770, used by Aven 65019ad8, reproduced a diagonal after moving an interior segment and rotating a diamond. The test used a fresh document.

Aven Canvas 9faa4c5 updates contour directions and validates stored corners in render/src/routing.rs. The session regression in render/src/links.rs checks rotation preview, cancellation, history and reopening. The routing sweep covers the twelve sockets on rectangles, ellipses and diamonds at five-degree intervals with either end rotated. The offscreen Metal check in render/src/macos.rs showed a rounded elbow meeting the sloping diamond edge with no diagonal span. The macOS preview uses the existing [canvas bridge](../platforms/macos/Sources/AvenUI/FolioCanvas.swift). The WASM check covers compilation. The original document and physical drag remain untested.

## Rotating a Bezier connection

Nick’s 21 December 2026 follow-up described a smooth path switching to right angles and back during rotation. A synthetic style switch and rotation on Aven cd88544e with Aven Canvas 9faa4c5 reproduced an angular detour while the line still had the smooth setting. The macOS [style buttons](../platforms/macos/Sources/AvenUI/FolioConnections.swift) keep their existing behavior.

Aven Canvas 6e60742 separates curved and right-angle detours in render/src/routing.rs. The rotation sweep checks every socket at five-degree intervals on three shapes with either end rotating. The sampled curves maintained tangent direction, cleared both shapes and avoided loops in the fixture. The session test in render/src/links.rs covers switching style, rotating, committing, reopening, undo and redo. Offscreen review of nine Metal views from render/src/macos.rs showed curved approaches at front, side and rear attachments. The full frame matched after reopening. The web target was compile-checked. Physical dragging and the original document remain unverified.

## Long curves at overview zoom

Nick’s 21 December 2026 image codex-clipboard-d86a02a7-a108-4fdb-aff7-98d4a0fae234.png showed a tight departure and a kink in a selected Bézier connection. A synthetic 18% view on Aven 341b4779 with Aven Canvas 6e60742 reproduced the issue. The end handles had a fixed length limit and the two sections met with different curvature.

Aven Canvas 36b2f38 uses a clamped cubic spline for automatic turns in render/src/routing.rs and extends visibility checks in render/src/links.rs to cover long curves. The rotation sweep checks matching curvature. Offscreen review of the large-curve test and nine rotation examples in render/src/macos.rs showed a wider departure and a continuous turn around the rotated edge. No control, focus, motion or file format changes are required. The review used synthetic drawings on macOS. The web target was compile-checked.

## Standalone sticky notes

Nick’s 21 December 2026 request retires Illustrated card from the palette in Aven d278fa49. The [toolbar](../platforms/macos/Sources/AvenUI/FolioToolbar.swift) exposes one Sticky note action at the same position in both Eidos and SwiftUI. The [Eidos label](../tools/folio-eidos/src/lib.rs) matches the button. No menu, alternate action or extra focus stop remains. Placement, inline typing and motion stay unchanged. Existing drawings keep their original objects and connections.

[Toolbar tests](../platforms/macos/Tests/AvenUITests/FolioToolbarTests.swift) cover the dedicated label, direct activation, absence of a menu and placement history. The [canvas tests](../platforms/macos/Tests/AvenUITests/FolioCanvasTests.swift) retain a legacy card fixture for rendering, connection history and reopening.

## Held Pencil strokes

Nick’s 21 December 2026 request adds optional shape recognition to the existing Freehand tool in Aven 8cc17f9a. Draw naturally, pause at the end to see the proposed geometry, then release to accept. Preserve the original samples until release so continued movement resumes the stroke. Keep ambiguous input freehand. Use the same ink, the same selection controls and the same undo behavior as direct placement. Keep closed outlines transparent until the user chooses a fill. A line has two editable ends. Circles and squares begin with equal dimensions and use ordinary shape handles after placement.

Aven Canvas 8b7accd introduced fitting, preview, document geometry and endpoint controls. On 21 December 2026 Nick requested a shorter pause and an animated transition in Aven 9ba3efa8 with Aven Canvas c2f51dd. Each host owns timing, pointer tolerance and reduced motion. Move the visible ink toward the fitted outline, preserving the drawing direction. Keep every intermediate frame transient. Releasing during the animation accepts the same vector as waiting for it to settle.

Aven Canvas f75c784 pairs points by distance along the original and fitted paths in render/src/morph.rs. Closed outlines match the winding and meet near the pen endpoints. The [native bridge](../platforms/macos/Sources/CAvenFolio/Folio.h) passes preview progress separately from recognition and commit. The [macOS canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) waits 600 ms within four logical points of a fixed position. A display link drives a 180 ms cubic ease-out unless Reduce Motion is on. The [toolbar](../platforms/macos/Sources/AvenUI/FolioToolbar.swift) explains the pause on hover.

[Headless AppKit tests](../platforms/macos/Tests/AvenUITests/FolioTransformTests.swift) exercise all four conversions, early release, release during interpolation, pointer drift, cancellation, resuming the original stroke, endpoint editing, labels and undo. Rust tests cover sparse corners, direction, tilt, zoom and rejected input. Offscreen Metal tests compare original ink, start, intermediate and final frames, commit and reopen. Physical pointer feel, live display pacing and interactive hosts outside macOS remain unverified. Older previews may reject pages containing the new line mark.

## Canvas shortcuts and camera motion

Nick’s 21 December 2026 request for Aven f45608af adds tool and history shortcuts, grid toggling, discoverable toolbar hints and smooth zoom and return. Keep plain keys local to focused canvases. Use the same command for a key, button or menu choice and show the effective shortcut wherever keyboard help is available. Preserve text composition, existing platform history bindings and direct manipulation.

The [Core catalog](../core/Sources/AvenCore/FolioShortcuts.swift) combines canvas keys with configured browser shortcuts. On macOS the [canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) dispatches through the [toolbar](../platforms/macos/Sources/AvenUI/FolioToolbar.swift). [Navigation](../platforms/macos/Sources/AvenUI/FolioNavigation.swift) drives eased progress on a view display link. Aven Canvas 49dae21 computes the destination and each interpolated camera. These changes preserve the local document and its history. Interactive shortcuts and motion are implemented on macOS.

[Headless tests](../platforms/macos/Tests/AvenUITests/FolioToolbarTests.swift) cover shortcuts, workspace overrides, grouped menu labels, repeat suppression, inline editing, media sheets, retargeting, interruption and offscreen Metal frames. The [navigation capture](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift) checks compact light and dark layouts. Rust tests cover the camera anchor, final position and unchanged drawing. Actual display pacing, live keyboard routing and VoiceOver remain unverified.

## Multiple selection and toolbar hover

On 21 December 2026 Nick reported missing hover and hints in Aven 090e3c49 and requested partial box selection, Command-click toggling, movement, resize, rotation and grouping. Use an immediate highlight for the hovered control and delayed help above the button. A hint should never intercept input. Keep Select responsible for dragging a selection box on blank paper. Preserve dedicated pan gestures. Show which objects intersect the box as it changes. Give the finished selection a single outer frame and retain the existing handles, rotation zones, modifier behavior and colors. Grouping is an explicit document edit. Plain selection is local and transient.

Aven Canvas c2f51dd handles intersections, shared transforms, group membership, local serialization and history. The [macOS canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) routes selection and [inline players](../platforms/macos/Sources/AvenUI/FolioInlinePlayers.swift) track media rotation and zoom. The [toolbar](../platforms/macos/Sources/AvenUI/FolioToolbar.swift) tracks the laid-out Eidos buttons in the owning window. The [editor](../platforms/macos/Sources/AvenUI/FolioPane.swift) supplies the toolbar stack height and contextual Group and Ungroup buttons. The [Core shortcuts](../core/Sources/AvenCore/FolioShortcuts.swift) keep those commands local to the active canvas selection.

[Headless selection tests](../platforms/macos/Tests/AvenUITests/FolioTransformTests.swift) cover partial selection, toggles, shortcuts, snapping, cancellation, save, reopen and undo. [Toolbar tests](../platforms/macos/Tests/AvenUITests/FolioToolbarTests.swift) exercise pointer entry and exit. The first [light and dark captures](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift) showed a tooltip obscuring the Group row. That build moved hints above the full stack. The [current tooltip design](#toolbar-tooltips) keeps them close to the control. [Player tests](../platforms/macos/Tests/AvenUITests/FolioInlinePlayerTests.swift) check the rotation pivot, pan and zoom without live playback. Hardware hover and VoiceOver remain unverified. Older previews may reject drawings with saved groups or rotated media and notes. Interactive support currently targets macOS.

## Toolbar tooltips

On 21 December 2026 Nick requested custom tooltips above each button in Aven 6cf689dc. The macOS palette previously positioned help relative to the entire stack, and the other floating controls relied on system help. These are observations from the Aven source and offscreen fixtures.

For pointer input, anchor a compact, opaque bubble to the hovered button. Give the action name priority, put the active keyboard binding in a separate keycap and reserve secondary text for useful gestures. Keep the pointer on the button when the bubble shifts to stay inside the pane. Allow placement below controls against the top edge. Keep controls stationary and hints out of the focus order. Expose help independently to assistive technology.

The [toolbar](../platforms/macos/Sources/AvenUI/FolioToolbar.swift) converts the final Eidos button bounds to top-origin coordinates. The [pane](../platforms/macos/Sources/AvenUI/FolioPane.swift) keeps the contextual row in layout but hides it during palette help to prevent a partial overlap. [SwiftUI tooltip layout](../platforms/macos/Sources/AvenUI/FolioTooltip.swift) draws one overlay outside scrolling controls and also serves [navigation](../platforms/macos/Sources/AvenUI/FolioNavigation.swift) and the inspector. This implementation uses Aven code and public AppKit and SwiftUI APIs.

[Toolbar tests](../platforms/macos/Tests/AvenUITests/FolioToolbarTests.swift) cover pane edges, wrapped rows, disabled buttons, hint dismissal, native button tooltip suppression and shortcut overrides. [Offscreen captures](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift) exercise both appearances and both palette widths. Physical pointer behavior and VoiceOver remain unverified.

## Zoomed strokes and sticky note controls

On 21 December 2026 Nick requested a change to stroke zoom and shape controls for sticky notes. The first pass interpreted zoom as proportional scaling. The clarification below supersedes that behavior. The source in Aven 39a7e3d9 and Aven Canvas f75c784 showed a minimum pixel width for thin strokes and excluded single sticky notes from shape handles.

Aven Canvas a34a72c used the camera scale for artwork widths and introduced the existing oriented transform frame for notes. The [native canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) prioritizes a handle over an overlapping text editor. The [inline editor](../platforms/macos/Sources/AvenUI/FolioInlineEditor.swift) and Metal use the same text bounds through the [canvas bridge](../platforms/macos/Sources/CAvenFolio/Folio.h). Notes retain their text controls and fold. Wrapping and clipping preserve the full note content through resizing. No new document fields are required.

Rust tests cover side and corner drags, proportional and centered resizing, rotation with attached connections and constrained notes. Offscreen Metal checks measured a two-unit stroke between 5% and 400% zoom and compared the live note with committed and reopened pixels. The rotated fixture showed eight handles, wrapped text and the folded corner inside the frame. [Headless macOS tests](../platforms/macos/Tests/AvenUITests/FolioTransformTests.swift) exercise inline editing, resize, snapped rotation, history and reopening. The shared renderer compiles for WebAssembly. Physical mouse and trackpad gestures, VoiceOver and interactive web editing remain unverified.

## Selection contours and stroke thickness

On 21 December 2026 Nick reported excess space above and to the left of a rotated diamond selected with a line in Aven a1c83d14 and Canvas a34a72c. The supplied screenshot was codex-clipboard-64b1031d-892a-44b6-b217-1e567727b73d.png. Nick also clarified that a 23 pt stroke should look equally thick at every zoom.

Canvas d69ba05 measures paths in group coordinates in render/src/selection.rs. It includes the outer radius of open strokes and keeps closed borders inside their contours. The camera refreshes the frame and its hit targets together. In render/src/marks.rs and render/src/link_paint.rs the display density determines stroke width in pixels. Label wrapping stays in document coordinates. Zoom leaves the saved document, inspector value, keyboard controls, focus and accessibility behavior unchanged.

The [headless macOS transform test](../platforms/macos/Tests/AvenUITests/FolioTransformTests.swift) testDiamondAndThickLineFrameTracksAnimatedZoom checks the frame during animated zoom. Rust tests cover curved outlines, rotated groups, resizing, reopening and hit testing. The offscreen Metal fixture in render/src/macos.rs showed the selection touching the diamond’s extrema and enclosing the line’s full width. At 1%, 18%, 100% and 400% zoom, 23 pt strokes measured 23 pixels at 1× and 46 pixels at 2×. The renderer compiled for WebAssembly. Physical gestures, VoiceOver and interactive web behavior remain unverified.

## Text emphasis

On 21 December 2026 Nick requested bold, italic, underline and strikethrough for standalone text, shape labels and sticky notes. Aven 986b809d and Canvas d69ba05 used whole-object text styles. The original toggles followed that scope. The [character formatting](#character-formatting) change supersedes it while text is highlighted.

The macOS [inspector](../platforms/macos/Sources/AvenUI/FolioInspector.swift) displays typographic samples with [shared actions](../platforms/macos/Sources/AvenUI/FolioFontControls.swift). The [canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) and [inline editor](../platforms/macos/Sources/AvenUI/FolioInlineEditor.swift) dispatch the same actions. The native text client reapplies font traits and decoration attributes to the storage and the typing attributes. Canvas 0b2da33 loads missing flags as off, selects faces using Parley and draws decorations with the glyphs in Metal.

[Headless formatting tests](../platforms/macos/Tests/AvenUITests/FolioFormattingTests.swift) cover shortcuts, typing with defaults, combined styles in all four families, selection preservation, undo, redo and reopening text, notes, rectangles, ellipses and diamonds. Offscreen inspection showed one row with active Bold and Underline at 620 points and two rows at 480 points. Metal checks cover each individual setting in all four families. Real window shortcut routing, VoiceOver and interactive web editing remain unverified.

## Live slider previews

On 21 December 2026 Nick requested continuous feedback for stroke width and other shape appearance values. In Aven abc209b7 the thumb and readout followed the drag while the drawing waited for release. The [measurement control](../platforms/macos/Sources/AvenUI/FolioInspector.swift) now sends distinct whole steps through the temporary style preview. [Connection thickness](../platforms/macos/Sources/AvenUI/FolioConnections.swift) uses the same gesture with the connection preview. Tool defaults change only on release. Existing color, opacity in the color picker and type size previews retain their own commit behavior.

[Formatting tests](../platforms/macos/Tests/AvenUITests/FolioFormattingTests.swift) and [connection tests](../platforms/macos/Tests/AvenUITests/FolioConnectionTests.swift) check cancellation, one save and undo. [Slider checks](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift) cover pointer mapping and offscreen layout. Canvas 6d3467e checks live Metal frames against the saved and canceled results in render/src/macos.rs. Physical popover dragging and VoiceOver remain unverified.

## Vertical alignment for shape labels

On 21 December 2026 Nick requested vertical alignment for shape labels. Aven b622eb65 with Canvas 6d3467e centered every shape label vertically. The [inspector](../platforms/macos/Sources/AvenUI/FolioInspector.swift) now shows three vertical choices during shape text editing. The [inline editor](../platforms/macos/Sources/AvenUI/FolioInlineEditor.swift) positions the native text container using the measured line block and available space. The macOS 26.5 SDK AppKit NSTextView.h documents the text container origin and symmetric insets. A one-sided offset avoids extra scrolling below bottom-aligned text. Canvas 24eacf1 persists the choice and aligns the rendered label within the existing clip.

[Formatting tests](../platforms/macos/Tests/AvenUITests/FolioFormattingTests.swift) cover multiline placement, selection, size previews, fixed shape bounds, undo, redo and reopening for rectangles, ellipses and diamonds. [Offscreen inspector captures](../platforms/macos/Tests/AvenUITests/FolioVisualTests.swift) show one, two and three rows at 680, 420 and 260 points respectively. Metal tests check glyph placement for all three positions. Physical pointer input, VoiceOver and interactive web editing remain unverified.

## Vertical alignment for sticky notes

On 21 December 2026 Nick requested the shape alignment options on sticky notes. In Aven 1633691a and Canvas 24eacf1, sticky notes displayed at the top even when their style stored the shape default of middle. The [inspector](../platforms/macos/Sources/AvenUI/FolioInspector.swift) now shows vertical alignment for the note tool, selected notes and inline editing. The [native editor](../platforms/macos/Sources/AvenUI/FolioInlineEditor.swift) uses the available space above wrapped note text. Standalone text is unchanged.

Canvas a96fce1 keeps version 1 notes top-aligned. It writes Folio page version 2 only when a note uses middle or bottom. The preceding preview cannot open those pages. Returning every note to top restores version 1 on save. The embedded geometry format stays the same.

[Headless formatting checks](../platforms/macos/Tests/AvenUITests/FolioFormattingTests.swift) exercise tool defaults, selection, multiline alignment, size previews, undo, redo and reopening. An offscreen capture showed the default top and left settings in the compact row. Canvas tests cover old styles and rendered positions after resizing and rotation. Physical input, VoiceOver and interactive web editing remain unverified.

## Sticky note paper

On 21 December 2026 Nick requested predefined backgrounds only for sticky notes. Aven b575f1a1 and Canvas a96fce1 used one yellow sheet and fold. Canvas 93132e8 supplies the eight paper and fold pairs, validates choices and stores the selected color in the existing fill field. The [note palette](../platforms/macos/Sources/AvenUI/FolioNotePaper.swift) reads these through the [session](../platforms/macos/Sources/AvenUI/FolioCanvas.swift). The [inspector](../platforms/macos/Sources/AvenUI/FolioInspector.swift) places Paper beside Text in the normal row and uses a folded sample in the compact layout.

[Headless tests](../platforms/macos/Tests/AvenUITests/FolioColorTests.swift) cover defaults, previews, cancellation, independent text style, one save, history and reopening. Light and dark captures showed two rows of folded samples with a checked current color and the compact inspector below. The Metal test samples the paper and fold for all presets during inline editing. Live popover input, VoiceOver and interactive web editing remain unverified.

## Sticky note fold size

On 21 December 2026 Nick reported poor fold visibility at low zoom in Aven c59d2df1 with Canvas 93132e8. Both the draft and placed paper multiplied the fold by camera zoom. Canvas 065b993 uses display scale for the fold in render/src/macos.rs and limits it at the nearest edge socket. The painted label clips against the paper outline where necessary. The native input client retains its rectangular editing area so the caret stays accessible.

The offscreen Metal test check_note_fold_zoom checks the inside corner position on both axes for drafts and committed notes at 1%, 18%, 100% and 400% zoom on 1× and 2× displays. It checks the small-note limit, unchanged saved data and the exposed canvas by a bottom-right label. Live trackpad zoom and inline composition near that corner remain unverified.

## Sticky note lift

On 21 December 2026 Nick requested a subtle shadow at the bend. Aven 05dc0020 with Canvas 065b993 showed a flat paper silhouette. Canvas 2586815 draws the shadow beneath the paper in paint_note in render/src/macos.rs. The same paint pass handles drafts and placed notes, including inline editing. The shadow follows the paper immediately under either motion setting and leaves the saved note, selection frame, focus, shortcuts and accessibility actions unchanged.

The offscreen Metal test check_note_corner_shadow compares pixels near the fold, farther away and at the pinned corner against a blank board at 18% and 100% zoom on 1× and 2× render targets. It also samples a rotated note. Visual review covered yellow, lilac and mint paper at both zoom levels. Live gestures and web rendering were outside these checks.

## Connector end caps

Meet the object with the tip of the marker. Stop the shaft within the marker, leave clear space around patterned dots and apply opacity once across the join. Preserve both socket positions. Automatic outside turns can move outward to make room for the marker. Retain manual waypoints and the full route for picking and label placement. This adds no interaction, shortcut, focus change, accessibility action or animation in either motion setting.

On 21 December 2026 Nick reported protruding strokes in Aven 9e239540 with Canvas 2586815. Aven screenshot codex-clipboard-f59cbf37-ad07-47e6-bbb2-72c1138ae729.png showed a line between an arrowhead and an ellipse. Canvas 6939fd6 updates render/src/link_paint.rs, links.rs and routing.rs. Offscreen Metal tests check_arrow_at_ellipse and check_connector_caps in render/src/macos.rs verify the taper on both routes, the outline at each end, uniform translucent joins and clearance for dotted arrows. Visual review included all four marker styles with solid, dashed and dotted lines. Live pointer use and browser rendering remain unverified.

## Dragging a copy

Keep the source visible and stationary. Show the copy at the original grab offset, with the same snapping and selection feedback as a move. Preserve relative stacking, groups and connections within the copied set. Leave connections to outside objects with the originals. Commit once at drop and allow cancellation without history.

On 21 December 2026 Nick requested Alt-drag duplication. Aven ac457605 with Canvas 6939fd6 moved the originals. The [macOS canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) starts a copy with Option after the drag threshold via [FolioBeginCopy](../platforms/macos/Sources/CAvenFolio/Folio.h). Canvas 060bc2d handles the preview and history in render/src/selection.rs and folio.rs. Its selection tests cover mixed objects, media, snapping, connection remapping and reopening. The offscreen Metal check compares both notes during the preview and checks cancellation. [Headless event tests](../platforms/macos/Tests/AvenUITests/FolioTransformTests.swift) cover click tolerance, modifier release, Escape, groups, one save and undo. Physical input, VoiceOver and live player interaction remain unverified. The web host has no binding yet.

## Saving from a browser split

Make a Folio as easy to find as a tab. Prioritize title matches when adding a pane and let the user narrow the command bar to local documents with the Folio prefix. Keep the page alive beside the drawing. A drag from the page or its address control should land where released, even if the canvas moves while the content loads. Use the canvas outline to signal acceptance and the existing media progress and error surfaces for feedback.

Preserve the context the user saw. An ordinary page link keeps its destination and a frozen view of the source pane at the current scroll position. Fill the area above the short title and address with that view. Make opening the destination an explicit action. An image becomes an editable image. Store the local bytes and preview alongside the document. Avoid contacting a page again just to render a saved card.

On 21 December 2026 Nick requested command-bar Folio lookup, split drops, cached images and links, visible-area previews and a separate Chromium-backed Aven. Aven 0f3213a3 already supported promotion and split routing with limited URL drops. The implementation uses Aven’s [command bar](../platforms/macos/Sources/AvenUI/CommandBar.swift), AppKit dragging and pasteboards, [Chromium capture and network bridge](../platforms/macos/chromium/embedder/aven_engine.mm), [Folio drop handler](../platforms/macos/Sources/AvenUI/FolioDrop.swift), [cache](../platforms/macos/Sources/AvenUI/FolioDropCache.swift) and Canvas 7835ffd for document positioning and history. [Browser checks](../platforms/macos/Sources/AvenUI/EngineSmokeFolio.swift) used the local color fixture and PNG in tools/smoke.py with signed Chromium 158.0.8127.18. The hidden split showed a rendered page and a native canvas. Simulated drops saved the expected red and blue samples, response bytes and a decodable image. Physical dragging remains to be checked.

## Pasting on the canvas

Give Paste to the focused editor. On an empty selection, add the object near the visible center and select it. Keep text fields and active selections safe from accidental insertion. Treat a complete playable link like Add Link. Preserve text containing a URL as text. Reuse the local image editor and the saved link card. Only capture a visible pane for a pasted URL when the addresses match. Without a captured viewport, use the destination’s public metadata and keep the address available even when the page cannot be reached.

On 21 December 2026 Nick requested clipboard handling and automatic link classification. Aven d7c58486 offered drag and drop and explicit media entry. The [canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) now participates in the existing macOS Edit menu responder chain. [Paste routing](../platforms/macos/Sources/AvenUI/FolioDrop.swift) uses the Aven provider parser and scoped network bridge. [Metadata extraction](../platforms/macos/Sources/AvenUI/FolioPagePreview.swift) uses Foundation’s HTML cleanup with external entity loading disabled and ImageIO for the thumbnail. Canvas 587ca40 handles plain text insertion. [Unit tests](../platforms/macos/Tests/AvenUITests/FolioDropTests.swift) use private pasteboards for selection protection, Unicode text, undo and provider identification. The [Chromium fixture](../platforms/macos/Sources/AvenUI/EngineSmokeFolio.swift) distinguishes a pasted page’s artwork from the visible split’s content.

On 22 December 2026 Nick reported that a recognized media link behaved differently when dragged and that images copied from screenshots or Mac apps failed to paste. Aven 99094a37 with Canvas 980f333 preferred a visible drag source’s screenshot to the provider and read just one image format. A private pasteboard reproduced failure with invalid PNG and valid TIFF. The exact contents of the reported clipboard are unknown.

Use the same player for the same URL. Let the gesture choose its location. [FolioDrop](../platforms/macos/Sources/AvenUI/FolioDrop.swift) resolves the provider before capture and checks alternative image representations. [FolioCanvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) routes the configured shortcut to the same Paste action and browser pasteboard. [Headless checks](../platforms/macos/Tests/AvenUITests/FolioDropTests.swift) cover all four providers, PNG, TIFF, an AppKit image, generic image data, alternate representations, reopening and undo. The signed Chromium 158.0.8127.18 fixture verified player parity in a split and both image paste paths with a private pasteboard.

## Inline media transforms

Treat an image, a saved page or a player as one object on the board. Select a live player by its title strip. Keep the resize squares above the content while leaving playback controls clickable. Drag a square to resize, hover just outside a corner to rotate and use the same modifiers as for shapes. Render each preview around its fixed point. Preserve the original media, crop and provider identity through transforms and history.

On 21 December 2026 Nick requested direct shape-style controls for images, links and media. In Aven 600eeb85 and Canvas 587ca40, a single media object could move but only a group exposed the full transform controls. Canvas 980f333 shares the oriented control frame, live pose and hit tests with [the macOS host](../platforms/macos/Sources/CAvenFolio/Folio.h). [Player controls](../platforms/macos/Sources/AvenUI/FolioPlayerControls.swift) mirror the outline over native views. [Inline players](../platforms/macos/Sources/AvenUI/FolioInlinePlayers.swift) derive a proportional viewport from the provider and card size across reopening. [Textures](../platforms/macos/Sources/AvenUI/FolioTextures.swift) refresh size-dependent playback posters after a resize.

The [native transform tests](../platforms/macos/Tests/AvenUITests/FolioTransformTests.swift) simulate drags and check the same player instance, handle hit testing, live rotation, undo and reopening. The [hidden browser test](../platforms/macos/Sources/AvenUI/EngineSmokeFolio.swift) with signed Chromium 158.0.8127.18 resized and reopened a cached link and a one-pixel image. Canvas tests covered all media kinds and Metal pixel checks verified rotation and cancellation. Physical gestures and streaming during resizing remain unverified.

## Link preview coverage

On 22 December 2026 Nick requested that link previews cover all available space. Aven ebf42670 fitted the image within a fixed rectangle and reused the card texture after changes in aspect ratio. Preserve the separate caption. Center the artwork, scale it proportionally until both axes are filled and clip the excess. Recalculate from cached artwork after a resize. Leave the original screenshot or image intact.

The macOS [card renderer](../platforms/macos/Sources/AvenUI/FolioDropCache.swift) computes the preview area from the saved card proportions. [Texture updates](../platforms/macos/Sources/AvenUI/FolioTextures.swift) keep the old image until the new crop is ready. [Pixel tests](../platforms/macos/Tests/AvenUITests/FolioDropTests.swift) sample all sides of the image area and check that the caption stays clear for landscape and portrait artwork on default, wide and tall cards.

## Folio tab header

Keep the header flush with the pane. In split view, share the existing title row with the browser’s hover controls. Keep the title and save action reachable on either side and hold the canvas in place when the controls appear.

On 22 December 2026 Nick reported an empty strip above a Folio tab. Aven 6db6d681 reserved the Reader inset above the editor in splits. [SplitBoard](../platforms/macos/Sources/AvenUI/SplitBoard.swift) now centers the strip inside the [Folio header](../platforms/macos/Sources/AvenUI/FolioPane.swift). The [hidden browser fixture](../platforms/macos/Sources/AvenUI/EngineSmokeFolio.swift) on Chromium 158.0.8127.18 confirmed that only the header and divider occupy space above the canvas and that the strip is centered. Physical hover, narrow-pane retry and VoiceOver remain unverified.

## Resizing content and selecting strokes

Scale media evenly and let the provider adapt to changes in the frame’s proportions. Keep native playback and the same web player mounted. For images and saved artwork, fill the frame by cropping equally on opposite sides. Preserve the original for later resizing. A text frame controls wrapping and clipping while the font controls set the glyph size. For single strokes, follow the actual ink with the connector halo and round grips. Keep rectangular handles for selections of several objects.

On 22 December 2026 Nick reported stretched media, missing text handles and box selection on strokes. In Aven 25e8eb8e and Canvas 980f333, the web player had a fixed layout and the renderer stretched textures to their frame. [Player layout](../platforms/macos/Sources/AvenUI/FolioInlinePlayers.swift) and [video posters](../platforms/macos/Sources/AvenUI/FolioMediaCard.swift) now preserve proportions. Canvas 4898fbfb shares connector controls in render/src/link_paint.rs, resolves text and stroke handles in transform.rs and computes texture coverage in media.rs.

[Native gesture tests](../platforms/macos/Tests/AvenUITests/FolioTransformTests.swift) cover all four provider layouts without streaming, text editing after resize and rotation, endpoint dragging and undo. The Canvas Metal test compares the halo and empty box edges with an unselected stroke. The hidden Chromium fixture verified saved link and image resize. Physical gestures, live third-party playback during resize and VoiceOver remain unverified.

## Inline text parity

On 22 December 2026 Nick reported changes in weight and position when editing a label. Around two seconds into his screen recording from 04.01.02, the diamond stays in place while its centered text moves down and gets heavier. Aven b0c27b16 and Canvas 4898fbfb replaced the painted glyphs with a separate native layout and scrolled to the end on entry.

Canvas deecc104 keeps the Metal glyphs and uses the same Parley layout for hit testing, marked text, selections and the caret. The [native input client](../platforms/macos/Sources/AvenUI/FolioInlineEditor.swift) handles keyboard input and composition. The [canvas](../platforms/macos/Sources/AvenUI/FolioCanvas.swift) exchanges temporary state and geometry through the [Folio API](../platforms/macos/Sources/CAvenFolio/Folio.h). Only intentional input or navigation requests overflow scrolling.

Metal tests compared whole frames before, during and after editing across zoom, rotation, alignment, wrapping, clipping and font styles, excluding caret and selection decorations. [Formatting tests](../platforms/macos/Tests/AvenUITests/FolioFormattingTests.swift) exercised native text input. The [hidden Chromium check](../platforms/macos/Sources/AvenUI/EngineSmokeFolio.swift) on 158.0.8127.18 measured the caret in a diamond, simulated a click at the first glyph, inserted a character and checked the saved text after blur. Physical input, a live input method and VoiceOver remain unverified.

## Character formatting

On 22 December 2026 Nick requested character-level emphasis, font, size and color in addition to whole-object formatting and a larger choice of fonts. Aven 8aa5089c and Canvas deecc104 stored one style per object. AppKit family and trait checks on the development Mac identified twelve more families with combined bold and italic faces.

Highlighting characters changes the target without moving focus, modifying the file or adding a history entry. Keep unrelated formatting intact across overlapping selections. Apply the same scope to live previews, toolbar controls and shortcuts, including a choice that matches the first character of a mixed range. Dismissing a preview restores each original span. Preserve native selection and keyboard access. Changes are immediate with either motion preference.

The [input client](../platforms/macos/Sources/AvenUI/FolioInlineEditor.swift) exchanges UTF-16 selection and replacement offsets with Canvas through the [Folio API](../platforms/macos/Sources/CAvenFolio/Folio.h). The [inspector](../platforms/macos/Sources/AvenUI/FolioInspector.swift) supplies explicit choices. Canvas a1e53642 maintains character ranges in `render/src/rich_text.rs`. Parley and Metal render the same glyphs in and out of edit mode. Inline undo uses the same snapshots as the drawing. Version 3 is required for new families or mixed text. No fonts ship with this change.

[Formatting tests](../platforms/macos/Tests/AvenUITests/FolioFormattingTests.swift) exercise all sixteen families, partial styling across object types, replacement, repeated letters, undo, redo and reopening. Rust and Metal tests cover overlapping ranges, invalid offsets, copying and focus parity. [Hidden Chromium coverage](../platforms/macos/Sources/AvenUI/EngineSmokeFolio.swift) passed on 158.0.8127.18 for a selected part of a shape label, undo and redo, and adjacent text. Physical keyboard and pointer interaction, VoiceOver, live composition and other platforms remain unverified.

## Library empty state

On 22 December 2026 Nick asked for an illustration in the style of Aven’s empty regular browser window. Aven 34b7438c used a generic photo symbol in the Folios Library. After integrating main 954c8999, the [shared sky](../platforms/macos/Sources/AvenUI/GlanceEmptyState.swift) retains the same sky disc, light and dark landscape, stars and proportional sizing for the browser, Glance and Folios. The original [Folio drawing](../platforms/macos/Sources/AvenUI/FolioIllustration.swift) turns the plane’s trail into an ink stroke on folded, dotted paper. The artwork uses local SwiftUI paths with no downloads or external assets.

Keep the artwork in the unselected Library pane. Give people a short heading and a direct local creation action. An open document always gets a clear drawing surface. [FolioPane](../platforms/macos/Sources/AvenUI/FolioPane.swift) shares the New Folio action with the list. [Development preview](../platforms/macos/Sources/AvenUI/AvenWindow.swift) starts on that pane. Private and locked contexts retain their restrictions.

[Offscreen checks](../platforms/macos/Tests/AvenUITests/FolioEmptyStateTests.swift) render both appearances at 200 and 640 points. Review covered the compact and full treatments, the folded corner and the pencil’s connection to the line. [Browser regression tests](../platforms/macos/Tests/AvenUITests/BrowserEmptyStateTests.swift) cover the existing plane and private and preview alternatives. The isolated Chromium 158.0.8127.18 Folio smoke suite checked the editor and split paths. Live VoiceOver and physical button activation remain unverified.

## Sharing before Orbit

**Identity boundary, 26 December 2026.** For [QUI-279](https://linear.app/quiddance/issue/QUI-279), Nick specified that Tessera must remain usable by independent applications without Folios. Both developer preview and distribution use Aven’s own protocol adapter. It supplies the JSON schema, origin checks, path, payload bounds and operation-specific enrollment policy. The identity library handles device registration and signing through its generic application interface. [Build and verification](../tools/folio-eidos/README.md#isolated-sharing-build) cover both variants. The preview keeps its separate credentials and the viewer remains read-only.

**Folio 1.0, 25 December 2026.** [QUI-208](https://linear.app/quiddance/issue/QUI-208) supersedes the earlier visitor editing experiment. Only the owner can publish edits. All public and invited viewers have read-only access regardless of Orbit status. The [current exchange](UI_BEHAVIOR.md) verifies owner edits, trusted browsers and loss of access.

**Requirements, 22 December 2026.** Nick requested private, invite-only and public Folios with no account or recovery flow at first share, remembered collaborators, and edits by visitors only while the owner has Orbit. The Debug preview now exposes the owner controls. The header still reports local save state. The popover separately reports publication state. Deleting a local document currently leaves any independently published snapshot online. Stop Sharing withdraws a publication before clearing its local sharing record.

**Implementation.** Aven 174a1a9e and canvas a1e5364 provide the starting editor. [FolioSharing](../platforms/macos/Sources/AvenUI/FolioSharing.swift) snapshots the saved document and referenced assets only. [FolioShareCrypto](../platforms/macos/Sources/AvenUI/FolioShareCrypto.swift) seals the payload and keeps publication keys and optional contact labels in a local journal protected by Keychain. [ManagedProvider](../platforms/macos/Sources/AvenUI/ManagedProvider.swift) uses an isolated preview store for the same Tessera principal across Folio and later Orbit operations. The native integration requires AVEN_FOLIO_SHARING=1, a development Tessera build, and Debug. On 22 December 2026 Nick reported the browser refusing the local certificate in aven-web 8413ae5. The SDK keeps pinned loopback TLS for owner operations. Debug links from FolioSharing.local use the separate guest service at http://127.0.0.1:29480 on the same Mac. The aven-web browser smoke check covers access without a trust exception.

The companion work starts at aven-web 59daab1 (folio-api), Tessera a129f50 (client and store), and QD Cloud da22503 (owner proof and billing). A new visitor claims a link and sends a short code separately to the owner. The owner can approve later and remember that browser for another document. A public link allows reading without a claim. The 22 December prototype required an explicit editor grant or an explicitly editable public link plus the owner's current Orbit eligibility. Switching visibility requires withdrawing the old publication and sharing afresh. A device lost before recovery setup can lose control of its publications. A recovery kit for Tessera does not back up the local Folio journal.

**Verification.** [FolioSharingTests](../platforms/macos/Tests/AvenUITests/FolioSharingTests.swift) cover private edits, inaccessible storage, orphaned assets, revision binding and withdrawal. The aven-web test-local.sh harness joined the native API, synthetic credential store, PostgreSQL and headless Chromium. It exercised approval, reopening, a guest write, conflict handling, owner updates, a remembered viewer and withdrawal. A separate TLS test used the SDK directly. Real Keychain persistence, production entitlement refresh, live synchronization, other browsers and interactive sharing remain unverified. The implementation follows the product decisions above and the named project sources. No external application research was used.

### Publication and future collaboration

On 22 December 2026 Nick requested native sharing controls and storage that can later support operational transformation or a similar algorithm. The sources were the Aven editor and sharing API at 703bf6c, aven-web 58f8e6c and the canvas Page, Document and Group types at a1e5364. The existing engine allocates the next number above the largest live handle, so handle reuse after deletion is expected. No third-party product implementation was used.

[Share Folio](../platforms/macos/Sources/AvenUI/FolioSharePanel.swift) keeps access control in the header. [FolioObjectIDs](../platforms/macos/Sources/AvenKit/FolioObjectIDs.swift) starts tracking UUIDs at first publication. [FolioLibrary](../platforms/macos/Sources/AvenKit/FolioLibrary.swift) persists those IDs with subsequent local edits. [FolioCheckpoint](../platforms/macos/Sources/AvenUI/FolioCheckpoint.swift) translates native handles, connector endpoints and group membership to UUIDs in the encrypted version 2 checkpoint. Paint order is explicit. A change contains its own ID, a publication-scoped writer ID, its base revision and component operations. The companion protocol is in aven-web folio-api/CHECKPOINT.md. Deleting and recreating an object gets a new ID. Group membership changes recreate the group. Private documents need no migration.

The 22 December integration fixture used a synthetic credential store and a disposable database. It opened the actual guest page in headless Chromium, checked the code and access, changed one text object through the browser API, reopened the document and checked conflict protection. The native controls were also rendered offscreen in both appearances. Real Keychain access, pointer and VoiceOver interaction, production billing and simultaneous merging remain unverified.

The signed Chromium 158.0.8127.18 development build passed all ten checks in the hidden Folio smoke suite on 22 December 2026, including the split header and editor regression checks. The dedicated Folio preview was relaunched with its existing isolated workspace. No release settings changed.

### Finding approval requests

On 22 December 2026 Nick reported that refreshing Share still showed no approval. In the local preview (Aven 37f806f, aven-web f7d4277), the service had a pending claim. The prior panel put verification inside the adaptive people list. The precise on-screen failure was unverified. The [popover](../platforms/macos/Sources/AvenUI/FolioSharePanel.swift) now gives the request its own space at the top. The [Library and editor](../platforms/macos/Sources/AvenUI/FolioPane.swift) surface the same request without a modal interruption. Only a visitor who has claimed an invitation counts toward the badge. Compare the code with the visitor before granting access. [Tests](../platforms/macos/Tests/AvenUITests/FolioSharingTests.swift) exercise the automatic transition with headless Chromium and a disposable owner. This design uses the user report and Aven’s own client and service.

### One-click approval

On 22 December 2026 Nick asked for an identical visual code on both devices, visitor-chosen names and immediate notification. This iteration builds on Aven 85af6ec and aven-web f7d4277. The [Share panel](../platforms/macos/Sources/AvenUI/FolioSharePanel.swift) presents each request independently. Keep the role next to the visitor’s chosen nickname. Treat nicknames as unverified. Display all forty comparison bits in a fixed order as eight emoji, with the hexadecimal representation available across platforms. Compare via a known chat or call before clicking. The UI no longer enforces manual transcription. Remembering a browser for other Folios requires a separate opt-in.

[FolioSharing](../platforms/macos/Sources/AvenUI/FolioSharing.swift) keeps approved nicknames in the local encrypted journal. [FolioShareCrypto](../platforms/macos/Sources/AvenUI/FolioShareCrypto.swift) and aven-web folio-api/web/guest.ts bind the encrypted nickname to this claim. The signed guest event stream carries status only. The browser requests the document separately. The local service uses process-local notifications. [Native tests](../platforms/macos/Tests/AvenUITests/FolioSharingTests.swift) and aven-web folio-api/tests/guest.mjs cover the offscreen request card, matching displays, waiting-page reload, automatic opening, an anonymous cancellation at mobile width and reuse of a remembered browser. The signed Chromium 158 preview passed ten hidden Folio regression checks. Interactive VoiceOver and browsers beyond Chromium remain unverified.

### Shared links in the browser

Opening a shared link starts on the drawing, fitted to the viewport. Keep the
native dotted paper, fixed-screen stroke widths, folded corners, connector
geometry and navigation plate. The percentage opens Fit all, Actual size
and presets. Recenter keeps the scale. Smaller screens move these controls
within thumb reach. Keep just the title, viewing status and refresh action
together. Reserve a separate corner for Get Aven outside the browser.
Shared links have no creation or editing surface, even inside Aven.

On 22 December 2026 Nick requested native visual parity and a read-only
viewer. The local comparison used Aven’s FolioNavigation, FolioControlPlate,
the aven-canvas Metal renderer and the same synthetic drawing in aven-web
folio-api/tests/viewer.mjs. The Rust viewer shares the camera and paths.
Browser text rasterization and the note shadow can differ. See UI_BEHAVIOR.md
for input, availability and verification.

### Collaboration and presence

On 22 December 2026 Nick requested a replaceable presence provider, real-time collaboration and a consistent local copy after reopening. The starting implementations were Aven 6f754ce, aven-canvas 599bee2 and aven-web 22a8098. They provided UUID-keyed encrypted checkpoints, revision preconditions and one-way viewer updates. This change uses Aven’s code and the stated product requirements. No third-party application research was used.

Use the local Folio file as the working copy. Sharing remains explicit. The open editor follows revisions independently of the approval panel. [FolioSharing](../platforms/macos/Sources/AvenUI/FolioSharing.swift) verifies an incoming checkpoint and reconciles it with the latest saved file after network waits. [FolioReplica](../platforms/macos/Sources/AvenUI/FolioReplica.swift) stores the encrypted ancestor and an outstanding write beside the local journal. The native and Wasm builds share the same three-way merge in aven-canvas render/src/collaboration.rs. PostgreSQL orders committed revisions. Clients merge independent components, preserve committed order for concurrent appends and flag incompatible changes. Keeping this logic on authorized clients preserves the invite encryption boundary. See aven-web folio-api/CHECKPOINT.md for the recovery protocol and limits.

Presence is disposable. Give a replacement provider a document-scoped session, sequence and world-space point, with both coordinates absent on exit. Keep a single latest movement while a message is in flight. The Mac sends at most about 15 updates per second from a visible, active canvas. The viewer maps the point through its own camera, never through the owner’s viewport. Keep the pointer a constant screen size, distinguish it from the local pointer and avoid intercepting gestures or announcing every movement.

[FolioSharingTests](../platforms/macos/Tests/AvenUITests/FolioSharingTests.swift) cover restart, interrupted saves and overlapping edits. The disposable aven-web exchange uses a synthetic owner, PostgreSQL and headless Chromium. Web editing controls, simultaneous character editing, undo across a remote replacement and production distribution remain out of scope for this preview.

The 22 December local run used aven-canvas 352ee16 and aven-web 4c7ee6c. It verified recovery after a lost acknowledgement and another writer’s commit, two browser clients rebasing from the same revision, live hydration into the Mac library, cursor projection at 125% and 100%, exit and withdrawal. The signed isolated Chromium 158 preview passed all ten hidden Folio smoke checks and relaunched. The cursor fixture supplies coordinates programmatically.

### In-progress edits

On 22 December 2026 Nick observed that only the cursor moved immediately. At Aven 4c30ac6, aven-canvas 352ee16 and aven-web 4c7ee6c, the viewer waited for a durable publication to display edits. The updated Rust editor projects the current gesture in render/src/folio.rs and links.rs without committing it to history. [FolioPreviews](../platforms/macos/Sources/AvenUI/FolioPreviews.swift) sends the first change immediately and coalesces subsequent samples about every 33 ms with one request in flight. The existing 500 ms publication batch remains independent. A preview never advances a replica or becomes a recovery source.

Keep the preview relative to one confirmed revision. Refresh an unfinished edit every second and expire it after three seconds of silence. The viewer uses its own camera and reuses unchanged media players. A new asset waits for publication. The local native-to-Chromium test withheld publication and checked successive stroke positions, drag, cancellation, text and undo against an unchanged server revision. It used synthetic input. Physical gestures, uncommitted input method composition and loose connector endpoints were not verified.

### Incremental web rendering

On 22 December 2026 Nick’s recording “Screen Recording 2026-12-22 at 18.05.56.mov” showed a sticky moving in Aven beside the shared viewer. Nick also reported intermittent lost embeds. The sampled frames alone did not establish why a provider failed. Reviewing Aven cf67857, aven-canvas 523d89b and aven-web 594240e showed that each preview replaced the drawing and restarted player observation.

Keep one web scene per open viewer. Key rendered objects by checkpoint UUID. The Wasm viewer in aven-canvas render/src/viewer.rs uses the existing pose and routing logic with indexed overlap checks in render/src/scene.rs. The aven-web folio-api/web scene updates placements, preserves decoded assets and reconciles changed content. Player lifetimes follow the object, provider and source. Use the individual reload control to recover a failed embed. A sustained viewport exit or overlap releases a frame after two seconds.

The disposable Chromium fixture in folio-api/tests/viewer.mjs checks DOM mutations during drag, connector motion and cancellation, continuous edits during player startup, cached preview resize, short and sustained exits, and targeted player reload. Live samples rendered Spotify, YouTube, YouTube Music and Apple Music. Playback continuity uses controlled frames. Physical input and audio output were not part of this check.
