extends RefCounted
## 单个友方按显示快照和已发生的战斗事件推进同一条 Spine 轨道。

const CharacterSpine := preload("res://scripts/character_spine.gd")
const ATTACK_WINDUP := 0.18
const ATTACK_MAX_SCALE := 1.6

var sprite: Node2D
var _role: String
var _path: String
var _animation := ""
var _attack_name: String
var _attack_seq := 0
var _elapsed := 0.0
var _action_duration := 0.0
var _action_rate := 1.0
var _action_facing := 1
var _loop_request := ""
# 只测量一次站姿；武器、倒地、动作切换和镜像不会更新头顶参考。
var _source_bounds := Rect2()
var _head_top: float


## 加载该职业的单套序列，以站姿定尺；单位反馈继续由父层绘制。
func attach(body: Node2D, role: String, spine: Dictionary) -> bool:
	sprite = CharacterSpine.create(role, spine)
	if sprite == null:
		return false
	_role = role
	_path = String(spine["asset_path"])
	_attack_name = String(spine.get("attack_animation", "attack"))
	_source_bounds = sprite.call("get_skeleton").call("get_bounds")
	if _source_bounds.size.y <= 0.0:
		var source_height := CharacterSpine.SOURCE_HEIGHT
		_source_bounds = Rect2(-source_height * 0.5, -source_height, source_height, source_height)
	_head_top = float(CharacterSpine.HEAD_TOP.get(role, _source_bounds.position.y))
	sprite.show_behind_parent = true
	body.add_child(sprite)
	return true


## 头顶采用站姿基准，位置根据当前显示脚点更新。
func head_top(unit: Dictionary, spine: Dictionary) -> Vector2:
	var size := CharacterSpine.display_scale(_role, float(unit["radius"]), spine)
	return (unit["pos"] as Vector2) + Vector2(0.0, _head_top * size)


## 点选用固定站姿轮廓；镜像只翻 X，Y 与父层文字保持正向。
func display_bounds(unit: Dictionary, spine: Dictionary) -> Rect2:
	var size := CharacterSpine.display_scale(_role, float(unit["radius"]), spine)
	var bounds := _source_bounds
	if float(sprite.call("get_skeleton").call("get_scale_x")) < 0.0:
		bounds.position.x = -bounds.end.x
	return Rect2((unit["pos"] as Vector2) + bounds.position * size, bounds.size * size)


## 倒地动作一旦播放就保持最后一帧，场景离开时统一释放。
func shows_death() -> bool:
	return _animation == "death"


## 消费真实动作通知，并按显示快照更新脚点。暂停时保持轨道帧和待播事件。
func advance(unit: Dictionary, attack: Dictionary, reactions: Dictionary, delta: float, paused: bool, spine: Dictionary) -> void:
	var motion: Dictionary = unit["motion"]
	var facing: int = motion.get("preview_facing", motion["facing"])
	var moving: bool = motion["moving"]
	var changed := false
	if not paused:
		if not unit["alive"]:
			if reactions.has("death") and not shows_death():
				var duration := CharacterSpine.animation_duration(sprite, _role, _path, "death")
				if duration > 0.0:
					_play("death", facing, duration)
					changed = true
		else:
			changed = _advance_alive(attack, reactions, facing, moving, delta)

	sprite.position = unit["pos"]
	sprite.scale = Vector2.ONE * CharacterSpine.display_scale(_role, float(unit["radius"]), spine)
	# 普攻保留起手方向及点地预览，倒地固定在触发方向。
	var display_facing := facing
	if _animation == _attack_name:
		display_facing = motion.get("preview_facing", _action_facing)
	elif shows_death():
		display_facing = _action_facing
	sprite.call("get_skeleton").call("set_scale_x", float(display_facing))
	if changed or paused:
		# 应用起手帧或显示变换，暂停和动作首帧都不推进时序。
		sprite.call("update_skeleton", 0.0)
	elif _action_duration > 0.0:
		# 单次动作到末尾后停止推进，倒地与缺循环素材都可以保留有效画面。
		var step := minf(delta, maxf(0.0, _action_duration - _elapsed))
		_elapsed += step
		sprite.call("update_skeleton", step * _action_rate)
	elif _animation == "run":
		sprite.call("update_skeleton", delta * float(spine.get("run_speed", 1.0)))
	else:
		sprite.call("update_skeleton", delta)


## 受击优先于施法，未结束的受击或施法盖过普攻；缺动作可以落到同帧其他有效通知。
func _advance_alive(attack: Dictionary, reactions: Dictionary, facing: int, moving: bool, delta: float) -> bool:
	var seq := int(attack.get("seq", 0))
	var attack_duration := 0.0
	if seq > _attack_seq:
		_attack_seq = seq
		attack_duration = CharacterSpine.animation_duration(sprite, _role, _path, _attack_name)
	var hit := CharacterSpine.animation_duration(sprite, _role, _path, "hit") if reactions.has("hit") else 0.0
	var cast := CharacterSpine.animation_duration(sprite, _role, _path, "cast") if reactions.has("cast") else 0.0
	if hit > 0.0:
		_play("hit", facing, hit)
		return true
	if _animation == "hit" and _elapsed < _action_duration:
		return false
	if cast > 0.0:
		_play("cast", facing, cast)
		return true
	if _animation == "cast" and _elapsed < _action_duration:
		return false
	if attack_duration > 0.0:
		var rate := minf(ATTACK_MAX_SCALE, attack_duration / float(attack["interval"]))
		_play(_attack_name, int(attack["facing"]), attack_duration, rate)
		return true
	if _animation == _attack_name and _elapsed < _action_duration:
		# 普攻沿用起手保护，起手结束后允许移动切回跑步。
		var next_elapsed := _elapsed + delta
		if next_elapsed < _action_duration and (not moving or next_elapsed < ATTACK_WINDUP):
			return false
	var next := "run" if moving else "idle"
	if next == _loop_request:
		return false
	_loop_request = next
	if next == _animation:
		return false
	if CharacterSpine.animation_duration(sprite, _role, _path, next) > 0.0:
		_play(next, facing)
		_loop_request = next
		return true
	return false


## 同一骨架和脚点切换动作，duration 为源时长，轨道计时使用实际播放秒数。
func _play(name: String, facing: int, duration: float = 0.0, rate: float = 1.0) -> void:
	_animation = name
	_elapsed = 0.0
	_action_duration = duration / rate
	_action_rate = rate
	_action_facing = facing
	_loop_request = ""
	sprite.call("get_animation_state").call("set_animation", name, duration == 0.0, 0)


## 当帧隐藏该职业节点，再在帧末释放。
func detach() -> void:
	sprite.hide()
	sprite.queue_free()
