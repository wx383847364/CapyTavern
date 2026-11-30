extends RefCounted
## 单个友方的战斗动画状态，依照显示快照和普攻起手事件推进。

const CharacterSpine := preload("res://scripts/character_spine.gd")

const ATTACK_WINDUP := 0.18
const ATTACK_MAX_SCALE := 1.6

var sprite: Node2D
var _animation := ""
var _attack_name: String
var _attack_duration: float
var _attack_seq := 0
var _attack_elapsed := 0.0
var _attack_scale := 1.0
var _attack_facing := 1


## 用角色行配置皮肤和普攻，记录动作原时长；单位反馈仍由父层画在角色前方。
func attach(body: Node2D, spine: Dictionary) -> bool:
	sprite = CharacterSpine.create(spine)
	if sprite == null:
		return false
	_attack_name = String(spine["attack_animation"])
	var data: Resource = sprite.call("get_skeleton_data_res")
	_attack_duration = float(data.call("find_animation", _attack_name).call("get_duration"))
	if not is_finite(_attack_duration) or _attack_duration <= 0.0:
		sprite.free()
		sprite = null
		return false
	sprite.show_behind_parent = true
	body.add_child(sprite)
	return true


## 暂停时只对齐显示脚点和缩放。跑步变速即时应用，待机与普攻保持原播放口径。
func advance(unit: Dictionary, attack: Dictionary, delta: float, paused: bool, spine: Dictionary) -> void:
	sprite.position = unit["pos"]
	var size := float(unit["radius"]) * 2.0 / CharacterSpine.SOURCE_HEIGHT * float(spine.get("scale", 1.0))
	var motion: Dictionary = unit["motion"]
	var facing: int = motion["facing"]
	var moving: bool = motion["moving"]
	var changed := false
	var attack_seq := int(attack.get("seq", 0))
	if not paused and attack_seq > _attack_seq:
		# 新出手立即接管，哪怕本步也在移动。旧事件不得重播或改朝向。
		_attack_seq = attack_seq
		_attack_elapsed = 0.0
		_attack_facing = int(attack["facing"])
		_attack_scale = minf(ATTACK_MAX_SCALE, _attack_duration / float(attack["interval"]))
		_play(_attack_name, _attack_scale)
		changed = true
	elif _animation == _attack_name and not paused:
		_attack_elapsed += delta
		if (_attack_elapsed >= ATTACK_WINDUP and moving) or _attack_elapsed * _attack_scale >= _attack_duration:
			_play("run" if moving else "idle", 1.0)
			changed = true
	elif _animation.is_empty() or not paused:
		var next := "run" if moving else "idle"
		if next != _animation:
			_play(next, 1.0)
			changed = true
	# 翻转骨架本身，避免 Godot 分解负 X 缩放时旋转宿主节点。
	sprite.scale = Vector2(size, size)
	sprite.call("get_skeleton").call("set_scale_x", float(_attack_facing if _animation == _attack_name else facing))
	if _animation == "run":
		sprite.call("set_time_scale", float(spine.get("run_speed", 1.0)))
	if changed or not paused:
		sprite.call("update_skeleton", 0.0 if changed else delta)


## 每次切换只改当前单位的第 0 轨，普攻播一遍，移动和待机循环。
func _play(name: String, speed: float) -> void:
	_animation = name
	var state: Object = sprite.call("get_animation_state")
	state.call("set_animation", name, name != _attack_name, 0)
	sprite.call("set_time_scale", speed)


## 同帧隐藏后再释放，倒地或结束当帧交还给占位绘制。
func detach() -> void:
	sprite.hide()
	sprite.queue_free()
