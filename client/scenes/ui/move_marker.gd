extends RefCounted
## 酒馆和战斗共用一次性落点动效；两个视图各自持有播放状态。

const MOVE_MARKER_MS := 460

var _move_marker_pos := Vector2.ZERO
var _move_marker_started := -MOVE_MARKER_MS
var _move_marker_color := Color.WHITE


## 一次有效的点地指令播放一次标记；再次点击同一落点也重新播放。
func play(pos: Vector2, attack_move: bool = false) -> void:
	_move_marker_pos = pos
	_move_marker_color = Color("ff625c") if attack_move else Color("a8f778")
	_move_marker_started = Time.get_ticks_msec()


## 圆环按地面透视压低，只在近侧加接触阴影和短高光；三枚箭头随环收拢并淡出。
func draw(canvas: CanvasItem, now: int) -> void:
	var progress := float(now - _move_marker_started) / MOVE_MARKER_MS
	if progress >= 1.0:
		return
	var contraction := 1.0 - pow(1.0 - progress, 3.0)
	var radius := lerpf(31.0, 18.0, contraction)
	var opacity := 1.0 - smoothstep(0.32, 1.0, progress)
	var ink := Color(_move_marker_color, opacity)
	var edge := Color(0.12, 0.09, 0.05, opacity * 0.82)
	var perspective := Vector2(1.0, 0.50)
	var ring := PackedVector2Array()
	var front_shadow := PackedVector2Array()
	var front_highlight := PackedVector2Array()
	for step in range(33):
		var angle := TAU * float(step) / 32.0
		var point := _move_marker_pos + Vector2.from_angle(angle) * radius * perspective
		ring.append(point)
		# 屏幕下半圈是近侧，阴影沿同一条地面弧线贴在环下方。
		if step >= 2 and step <= 14:
			front_shadow.append(point + Vector2(0.0, 1.8))
		if step >= 3 and step <= 11:
			front_highlight.append(point - Vector2(0.0, 0.6))
	canvas.draw_polyline(front_shadow, Color(0.13, 0.09, 0.05, opacity * 0.34), 2.8, true)
	canvas.draw_polyline(ring, edge, 4.0, true)
	canvas.draw_polyline(ring, ink, 1.6, true)
	canvas.draw_polyline(front_highlight, Color(Color("fff0de"), opacity * 0.60), 1.0, true)
	for index in range(3):
		var outward := Vector2.from_angle(-PI / 2.0 + index * TAU / 3.0)
		var side := outward.orthogonal() * 4.5
		var tail := outward * (radius * 0.77)
		var arrow := PackedVector2Array()
		for point: Vector2 in [tail + side, tail - outward * 3.0, tail - side, tail - outward * 9.0]:
			arrow.append(_move_marker_pos + point * perspective)
		canvas.draw_colored_polygon(arrow, ink)
		arrow.append(arrow[0])
		canvas.draw_polyline(arrow, edge, 1.3, true)


## 暂停和结算时清掉还在播放的落点标记。
func clear() -> void:
	_move_marker_started = -MOVE_MARKER_MS
