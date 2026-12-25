class_name MobileLayout
extends RefCounted

## Shared logical-pixel safe-area and layout helpers for the mobile HUD.
## Android cutouts/notches are reported by DisplayServer in physical screen
## pixels; UI/touch coordinates use viewport logical units (canvas_items,
## aspect expand), so the safe rect is converted by ratio here.

static func normalize_safe_rect(viewport_size: Vector2, window_size: Vector2, display_safe: Rect2i, window_position: Vector2i) -> Rect2:
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return Rect2(Vector2.ZERO, viewport_size)
	if window_size.x <= 0.0 or window_size.y <= 0.0 or display_safe.size.x <= 0 or display_safe.size.y <= 0:
		return Rect2(Vector2.ZERO, viewport_size)
	var left_px := float(display_safe.position.x - window_position.x)
	var top_px := float(display_safe.position.y - window_position.y)
	var right_px := float(display_safe.end.x - window_position.x)
	var bottom_px := float(display_safe.end.y - window_position.y)
	var sx := viewport_size.x / window_size.x
	var sy := viewport_size.y / window_size.y
	var x0 := clampf(left_px * sx, 0.0, viewport_size.x * 0.18)
	var y0 := clampf(top_px * sy, 0.0, viewport_size.y * 0.18)
	var x1 := clampf(right_px * sx, viewport_size.x * 0.82, viewport_size.x)
	var y1 := clampf(bottom_px * sy, viewport_size.y * 0.82, viewport_size.y)
	if x1 - x0 < viewport_size.x * 0.5 or y1 - y0 < viewport_size.y * 0.5:
		return Rect2(Vector2.ZERO, viewport_size)
	return Rect2(Vector2(x0, y0), Vector2(x1 - x0, y1 - y0))

static func get_safe_rect(viewport_size: Vector2) -> Rect2:
	if DisplayServer.get_name().contains("headless"):
		return Rect2(Vector2.ZERO, viewport_size)
	var display_safe := DisplayServer.get_display_safe_area()
	var window_size_i := DisplayServer.window_get_size()
	var window_pos_i := DisplayServer.window_get_position()
	return normalize_safe_rect(viewport_size, Vector2(window_size_i), display_safe, window_pos_i)
