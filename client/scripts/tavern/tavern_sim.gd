extends RefCounted
## 酒馆逻辑（纯数据、固定步长，不依赖场景和动画）。
## 规则出处：doc/方案与数据/游戏操作功能设计.md §1.1～§1.4。
##   - 只有队长一个角色；右键点地或持续方向输入移动，点交互点先走近、到达后才开面板；走过范围不自动开。
##   - 同一时刻只有一个待交互对象，最新的命令替换旧的；不合法的点击不覆盖原合法命令。
##   - 面板打开：队长站住、取消待交互，场景点击和右键都不处理；一次 Esc 只关一层。
##   - 失去焦点：停步并取消待交互。
##   - 没有队长（零成员）：点交互点直接开对应面板。
## 位置不进存档，重启回默认落点。

const TavernEvents := preload("res://scripts/tavern/tavern_events.gd")
const TavernNav := preload("res://scripts/tavern/tavern_nav.gd")
const TavernLayout := preload("res://scripts/data/tavern_layout.gd")
const MOVE_EVENT_INTERVAL := 0.05

var layout: Dictionary = {}
var events: TavernEvents
var nav: TavernNav = TavernNav.new()
var time: float = 0.0

var has_captain: bool = false
var captain_generation := 0
var captain_class: String = ""
var captain_pos: Vector2 = Vector2.ZERO
## 朝向（弧度），换队长时保持。
var captain_facing: float = 0.0

## 方向输入与当前路径互斥，路径包含起点。
var move_direction := Vector2.ZERO
var path: Array[Vector2] = []
var path_index: int = 0
var path_revision := 0
var _move_event_due := INF
var destination: Vector2 = Vector2.ZERO
## 待交互对象 id，空表示没有。
var pending_object: String = ""
## 当前打开的面板 kind，空表示没有。
var panel: String = ""
var hovered_object: String = ""

var _objects: Dictionary = {}   # id -> {kind, name, rect, approach, range}
var _roles: Dictionary = {}
var _layout_speed: float = 220.0
# 按职业键保留本大厅的临时覆盖，换回队长时仍用该队长自己的值。
var debug_speeds: Dictionary[String, float] = {}
var _eps: float = 4.0


## 初始化导航和大厅角色表；单独使用布局的调用方仍以布局移速为默认。
func setup(tavern_layout: Dictionary, bus: TavernEvents, roles: Dictionary = {}) -> void:
	layout = tavern_layout
	events = bus
	nav = TavernNav.new()
	nav.setup(layout)
	_layout_speed = float(layout["captain"]["speed"])
	_roles = roles
	debug_speeds.clear()
	_eps = float(layout["arrive_eps"])
	_objects.clear()
	for entry: Dictionary in layout["objects"]:
		_objects[String(entry["id"])] = {
			"kind": String(entry["kind"]),
			"name": String(entry["name"]),
			"rect": TavernLayout.rect_of(entry),
			"approach": TavernLayout.point_of(entry["approach"]),
			"range": float(entry["range"]),
		}


# ── 队长 ──

## 每次生成都开启新的实体代次，同一位置重生也不能复用旧轨道。
func spawn_captain(class_id: String, pos: Vector2) -> void:
	captain_generation += 1
	has_captain = true
	captain_class = class_id
	captain_pos = pos
	_clear_motion()
	events.fire(&"captain_spawned", [class_id, pos])


func remove_captain() -> void:
	if has_captain:
		has_captain = false
		captain_class = ""
		_clear_motion()
		events.fire(&"captain_removed", [])


## 换队长只换形象：位置、朝向、槽位都不动，不发 tavern_captain_moved；
## 按操作稿 §1.6 取消原移动和待交互。
func swap_captain_class(class_id: String) -> void:
	if not has_captain:
		return
	captain_class = class_id
	if is_moving():
		_stop("captain_swapped")
	_cancel_pending("captain_swapped")


func spawn_pos() -> Vector2:
	return TavernLayout.point_of(layout["spawn"])


func default_pos() -> Vector2:
	return TavernLayout.point_of(layout["default_pos"])


## 路线与持续走位都算移动状态。
func is_moving() -> bool:
	return not path.is_empty() or not move_direction.is_zero_approx()


# ── 命令 ──

func _ok(extra: Dictionary = {}) -> Dictionary:
	var result := {"ok": true, "reason": ""}
	result.merge(extra)
	return result


func _reject(kind: String, reason: String) -> Dictionary:
	events.fire(&"command_rejected", [kind, reason])
	return {"ok": false, "reason": reason}


## 右键走向可达地面，只有有效落点才接管当前移动。
func click_ground(pos: Vector2) -> Dictionary:
	if panel != "":
		return _reject("move", "panel_open")
	if not has_captain:
		return _reject("move", "no_captain")
	var route := nav.find_path(captain_pos, pos)
	if not bool(route["ok"]):
		return _reject("move", String(route["reason"]))
	_cancel_pending("ground_click")
	_begin_path(route["path"])
	events.fire(&"move_ordered", [pos, path.size()])
	return _ok({"waypoints": path.size()})


## 左键点交互点。
func click_object(object_id: String) -> Dictionary:
	if not _objects.has(object_id):
		return _reject("interact", "unknown_object")
	var info: Dictionary = _objects[object_id]
	if panel != "":
		return _reject("interact", "panel_open")
	if not has_captain:
		# 零成员：场景里没有角色可走，直接开面板
		events.fire(&"interact_requested", [object_id, info["kind"]])
		open_panel(String(info["kind"]))
		return _ok({"opened": true})
	if pending_object == object_id:
		# 连续点同一对象只保留一次请求
		return _ok({"duplicate": true})
	events.fire(&"interact_requested", [object_id, info["kind"]])
	if _in_range(info):
		_cancel_pending("opened_in_range")
		open_panel(String(info["kind"]))
		return _ok({"opened": true})
	var route := nav.find_path(captain_pos, info["approach"])
	if not bool(route["ok"]):
		return _reject("interact", "approach_unreachable")
	if pending_object != "":
		events.fire(&"interact_replaced", [pending_object, object_id])
	pending_object = object_id
	_begin_path(route["path"])
	events.fire(&"move_ordered", [info["approach"], path.size()])
	return _ok({"waypoints": path.size()})


## 持续方向输入覆盖鼠标路线；松开只停止本次持续走位。
func set_move_direction(direction: Vector2) -> void:
	if direction.is_zero_approx():
		if not move_direction.is_zero_approx():
			_stop("direction_released")
		return
	if not has_captain or panel != "":
		return
	if move_direction.is_zero_approx():
		if not path.is_empty():
			_stop("direction_input")
		_cancel_pending("direction_input")
	move_direction = direction.limit_length()


## 打开面板（场景交互到达、常驻按钮都走这里）。已开着同一个面板时什么也不做；
## 开着别的面板就先关再开，永不叠加。队长站住，待交互清掉。
func open_panel(kind: String) -> Dictionary:
	if not TavernLayout.KINDS.has(kind):
		return _reject("panel", "unknown_panel")
	if panel == kind:
		return _ok({"changed": false})
	if panel != "":
		var previous := panel
		panel = ""
		events.fire(&"panel_closed", [previous])
	if is_moving():
		_stop("panel_opened")
	_cancel_pending("panel_opened")
	panel = kind
	events.fire(&"panel_opened", [kind])
	return _ok({"changed": true})


## 关掉当前面板。返回是否真的关了一个。
func close_panel() -> bool:
	if panel == "":
		return false
	var previous := panel
	panel = ""
	events.fire(&"panel_closed", [previous])
	return true


## Esc 一次只处理一层。P3a 只有面板一层；没有面板时返回 false（以后是打开菜单）。
func escape() -> bool:
	return close_panel()


## 失去程序焦点：停步并取消待交互，回来后等新输入。
func focus_lost() -> void:
	if is_moving():
		_stop("focus_lost")
	_cancel_pending("focus_lost")


func set_hover(pos: Vector2) -> void:
	hovered_object = object_at(pos) if panel == "" else ""


# ── 查询 ──

func object_at(pos: Vector2) -> String:
	for object_id: String in _objects:
		if (_objects[object_id]["rect"] as Rect2).grow(6.0).has_point(pos):
			return object_id
	return ""


func object_info(object_id: String) -> Dictionary:
	return _objects.get(object_id, {})


func object_ids() -> Array:
	return _objects.keys()


## 点在队长身上（点队长自己不做任何事）。
func captain_at(pos: Vector2) -> bool:
	return has_captain and pos.distance_to(captain_pos) <= float(layout["captain"]["radius"])


func _in_range(info: Dictionary) -> bool:
	return captain_pos.distance_to(info["approach"]) <= float(info["range"])


# ── 推进 ──

## 取指定队长的表内默认移速；旧布局或缺失角色行沿用原速度。
func default_speed(class_id: String) -> float:
	return float(_roles.get(class_id, {}).get("tavern_speed", _layout_speed))


## 方向、点地及交互靠近共用同一个实际移速。
func captain_speed() -> float:
	return debug_speeds.get(captain_class, default_speed(captain_class))


## 从画面脚点试走已验路线的首段，靠近障碍时只让权威路线带过转角。
func preview_ground_move(from: Vector2, step: float) -> Vector2:
	if path_index >= path.size():
		return from
	var budget := captain_speed() * step
	var first := path[path_index]
	var to := from.move_toward(first, minf(budget * 0.5, captain_pos.distance_to(first)))
	if to.distance_to(captain_pos) > budget * 1.5 + 0.001 or not nav.segment_clear(from, to):
		return from
	return to


## 保持公共信号每 50 毫秒一次，终点立即发；用绝对截止时刻防止取整累积漂移。
func _publish_move(dt: float, arrived: bool) -> void:
	if _move_event_due == INF:
		_move_event_due = time - dt + MOVE_EVENT_INTERVAL
	if arrived:
		_move_event_due = INF
	elif time + 0.0000000001 < _move_event_due:
		return
	else:
		_move_event_due += (floorf((time - _move_event_due + 0.0000000001) / MOVE_EVENT_INTERVAL) + 1.0) * MOVE_EVENT_INTERVAL
	events.fire(&"tavern_captain_moved", [captain_pos])


## 推进权威移动，可将本步实际抵达的路点写入调用方的显示缓冲。
func step(dt: float, corners := PackedVector2Array()) -> void:
	time += dt
	events.now = time
	if panel != "":
		return
	if not move_direction.is_zero_approx():
		var next := nav.step_direction(captain_pos, move_direction * captain_speed() * dt)
		if not next.is_equal_approx(captain_pos):
			captain_facing = (next - captain_pos).angle()
			captain_pos = next
			_publish_move(dt, false)
		else:
			_move_event_due = INF
		return
	if path.is_empty():
		_move_event_due = INF
		return
	var budget := captain_speed() * dt
	var moved := false
	while budget > 0.0 and path_index < path.size():
		var target := path[path_index]
		var distance := captain_pos.distance_to(target)
		if distance <= 0.0001:
			# 抵达时精确落到目标，避免近点残差被报告成最终位置。
			moved = moved or captain_pos != target
			captain_pos = target
			path_index += 1
			continue
		var next_pos := captain_pos
		var arrived_point := false
		if distance <= budget:
			next_pos = target
			budget -= distance
			arrived_point = true
		else:
			next_pos = captain_pos + (target - captain_pos) / distance * budget
			budget = 0.0
		if not nav.on_path_ok(next_pos):
			_stop("path_invalid")
			events.fire(&"command_rejected", ["move", "path_invalid"])
			_cancel_pending("path_invalid")
			return
		captain_facing = (target - captain_pos).angle()
		captain_pos = next_pos
		moved = true
		if arrived_point:
			# 只记录实际抵达的转折，目的地由最终位置提供。
			if path_index + 1 < path.size():
				corners.append(next_pos)
			path_index += 1
	var arrived := path_index >= path.size()
	if moved:
		_publish_move(dt, arrived)
	if arrived:
		_arrive()


## 终点事件已发布，随后结束路线或打开等待的交互面板。
func _arrive() -> void:
	_move_event_due = INF
	path.clear()
	path_index = 0
	var object_id := pending_object
	pending_object = ""
	if object_id != "":
		var info: Dictionary = _objects[object_id]
		open_panel(String(info["kind"]))


## 有效鼠标路线接管持续输入，保留精确终点。
func _begin_path(route: Array) -> void:
	path_revision += 1
	move_direction = Vector2.ZERO
	path.clear()
	for point: Vector2 in route:
		path.append(point)
	path_index = 1
	destination = path[path.size() - 1]


## 清空两种移动，并记录本次停步原因。
func _stop(why: String) -> void:
	_move_event_due = INF
	move_direction = Vector2.ZERO
	path.clear()
	path_index = 0
	events.fire(&"movement_stopped", [why, captain_pos])


func _cancel_pending(why: String) -> void:
	if pending_object != "":
		events.fire(&"interact_cancelled", [pending_object, why])
		pending_object = ""


## 生成或移除队长时清除角色的全部移动状态。
func _clear_motion() -> void:
	_move_event_due = INF
	move_direction = Vector2.ZERO
	path.clear()
	path_index = 0
	pending_object = ""


func snapshot() -> Dictionary:
	return {
		"has_captain": has_captain,
		"class_id": captain_class,
		"pos": captain_pos,
		"facing": captain_facing,
		"moving": not path.is_empty(),
		"path": path.duplicate(),
		"path_index": path_index,
		"destination": destination,
		"pending": pending_object,
		"panel": panel,
		"hover": hovered_object,
		"time": time,
	}
