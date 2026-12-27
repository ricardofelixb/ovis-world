# XR travel integration

Instantiate `preload("res://xr/travel/travel.gd").new()` under the active world. The component has no input or process callbacks of its own.

- `bind_rig(origin: Node3D, tracked_eye: Node3D)` takes the `XROrigin3D` and its tracked camera, or equivalent test nodes. The eye must be a descendant of the origin. Travel writes only the origin's world transform.
- `bind_floor(walk: NavigationRegion3D, plan: FloorPlan, pointer: Pointer)` takes the active Walk region, its `floor_plan`, and the live desktop pointer. Bind after the region is in the tree and its navigation map has synchronized. Bind again when the floor or region changes.
- `advance(delta: float, frame: Travel.InputFrame)` runs once per rendered frame before drawing. Sample `origin_pose` from the bound origin each time and pass the controller or hand's world `aim_pose`, with negative Z forward. Set `tracking_valid` for the rig and `aim_valid` for the aim pose independently. Pass `move_stick` with positive Y forward and positive X right, `turn_stick` with positive X turning right, `back`, and `reduced_motion`.
- `snap_degrees` takes `Travel.SnapAngle.DEGREES_30` or `DEGREES_45`. `smooth_walk` defaults off. Reduced motion keeps snap turning and overrides smooth walking with teleport. Back, tracking loss, or `cancel_input()` clears the preview and requires both sticks to go neutral before movement can resume. Call `cancel_input()` when another mode takes input.

## Covered movement

`request_relocation(resolve: Callable) -> bool` queues a synchronous resolver returning `Travel.Destination` or `null`. Call it with the existing desktop Ctrl+Tab or Ctrl+Shift+E destination selection, not a second tour or alert selector. Capture the chosen identity, then revalidate and resolve the live approach inside the resolver. A moved lounge seat or laptop can change the target; a stale identity or withdrawn presentation must return `null`.

`Travel.Destination.new(feet: Vector3, face := Vector3.INF, arrival := Vector3.INF)` takes a world-space feet point and an optional world-space yaw target. For floor switches, perform the canonical floor commit under cover. If the active floor binding changes, bind the new ready region there. Pass its canonical arrival point as `arrival`, even if the floors share a map. Use the same point for `feet` to arrive at the lift, or pass the live desk or board approach as `feet`. Travel checks navigation from that reference before moving the origin. The resolver owns validating any floor commit it makes. Travel does not roll it back.

A queued request covers the first frame, resolves on the next frame while still covered, and reveals on the following frame with `relocation_finished(applied: bool)`. Back or tracking loss before resolution skips the resolver. Defer focus or acknowledgment until `applied` is true. `request_return() -> bool` queues the same cover sequence for the last valid anchor on the current binding, and checks that the anchor is still safe at commit.

`preview`, `preview_point`, `preview_arc`, `vignette`, `relocating`, and `cover` expose feedback state. World markers and the per-eye 3D comfort overlay are built in. Keep legacy `CanvasLayer` HUDs hidden in XR; they draw above the 3D cover.
