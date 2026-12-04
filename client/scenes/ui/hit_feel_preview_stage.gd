extends Control
## 打击感调试的独立演出区，只呈现本地预览事件并播放试听音。

const STAGE_ART := preload("res://assets/ui/battle/hit_feel_stage.png")
const BACKDROP := Rect2(0, 0, 1002, 365)
const WOOD_TARGET := Rect2(0, 369, 145, 148)
const ACTOR_ORIGIN_X := 0.386
const ACTOR_FEET_Y := 286.0
const TARGET_X := 0.687
const TARGET_FEET_Y := 279.0
const SOUND_PITCH := {"木击": 176.0, "挥击": 415.0, "重击": 115.0}

var world: Node2D
var dummy := false
var label: Label
var frame_name: Label
var actor: Node2D
var _effects: Array[Dictionary] = []
var _audio: Array[AudioStreamPlayer] = []
var _streams: Dictionary[String, AudioStreamWAV] = {}
var _overlay: Node2D
var _next_voice := 0
var _age := 0.0
var _label_until := 0.0


## 按已验收设计图的 1002×365 演出区构图，动态角色和镜头仍在本地实时播放。
func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size.y = BACKDROP.size.y
	draw.connect(_draw_backdrop)
	world = Node2D.new()
	add_child(world)
	world.draw.connect(_draw_world)
	_overlay = Node2D.new()
	_overlay.z_index = 1
	world.add_child(_overlay)
	_overlay.draw.connect(_draw_effects)
	for asset: String in SOUND_PITCH:
		_streams[asset] = _create_sound(SOUND_PITCH[asset])
	for i in 4:
		var voice := AudioStreamPlayer.new()
		_audio.append(voice)
		add_child(voice)
	var stage_badge := _badge(Vector2(15.0, 14.0))
	stage_badge.custom_minimum_size = Vector2(72, 30)
	label = Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 13)
	label.text = "演出预览"
	stage_badge.add_child(label)
	var frame_badge := _badge(Vector2(15.0, BACKDROP.size.y - 43.0))
	frame_badge.custom_minimum_size.y = 29
	var labels := HBoxContainer.new()
	labels.mouse_filter = Control.MOUSE_FILTER_IGNORE
	labels.add_theme_constant_override("separation", 9)
	frame_badge.add_child(labels)
	var caption := Label.new()
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	caption.add_theme_font_size_override("font_size", 12)
	caption.add_theme_color_override("font_color", Color("c0ae99"))
	caption.text = "当前帧"
	labels.add_child(caption)
	frame_name = Label.new()
	frame_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame_name.add_theme_font_override("font", get_theme_font("font", "HitFeelMono"))
	frame_name.add_theme_font_size_override("font_size", 12)
	labels.add_child(frame_name)
	resized.connect(_redraw)


## 标题和当前帧使用原图的小型铜棕描边。
func _badge(at: Vector2) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.position = at
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := StyleBoxFlat.new()
	box.bg_color = Color("221811")
	box.border_color = Color("775439")
	box.set_border_width_all(1)
	box.set_corner_radius_all(6)
	box.content_margin_left = 9.0
	box.content_margin_right = 9.0
	box.content_margin_top = 5.0
	box.content_margin_bottom = 5.0
	panel.add_theme_stylebox_override("panel", box)
	add_child(panel)
	return panel


## 每场景只传入共享加载器创建的角色；演出区用相同脚点放大显示。
func set_actor(sprite: Node2D) -> void:
	actor = sprite
	if actor != null:
		world.add_child(actor)
	_redraw()


## 时间轴一次触发一个事件；不同轨道可在同一源时间叠加。
func trigger(event: Dictionary) -> void:
	var effect := event.duplicate()
	effect["start"] = _age
	if effect["type"] == "音效":
		_play_sound(effect)
	else:
		_effects.append(effect)
	label.text = "演出预览 · " + String(effect["type"])
	_label_until = _age + 0.25
	_redraw()


## 暂停定位、换档和关闭时结束演出反馈，避免音效或震屏残留。
func clear_effects() -> void:
	_effects.clear()
	_age = 0.0
	_label_until = 0.0
	world.position = Vector2.ZERO
	label.text = "演出预览"
	for voice in _audio:
		voice.stop()
	_redraw()


## 演出反馈按实际经过时间推进，和受顿帧影响的动作游标分别计时。
func advance(delta: float) -> void:
	_age += delta
	var active := not _effects.is_empty()
	for i in range(_effects.size() - 1, -1, -1):
		var event := _effects[i]
		if _age - float(event["start"]) >= _seconds(event):
			_effects.remove_at(i)
	if _effects.is_empty() and _age >= _label_until and label.text != "演出预览":
		label.text = "演出预览"
	if active:
		_redraw()


## 相同锚点在角色和目标上分别定位放大视图，震屏移动整个矿洞演出区。
func _redraw() -> void:
	var shake := Vector2.ZERO
	var jitter := 0.0
	for event in _effects:
		var elapsed := _elapsed(event)
		if event["type"] == "震屏":
			var amplitude := (1.0 - _progress(event)) * float(event["px"])
			shake += Vector2(sin(elapsed * 128.0), cos(elapsed * 160.0)) * amplitude
		elif event["type"] == "顿帧" and not event["target_only"]:
			jitter += sin(elapsed * 160.0) * float(event["jitter"])
	world.position = shake.limit_length(24.0)
	if actor != null:
		actor.position = Vector2(size.x * ACTOR_ORIGIN_X + jitter, ACTOR_FEET_Y)
	world.queue_redraw()
	_overlay.queue_redraw()


## 背景使用原图复合后的尺寸和像素；震屏边缘以同一背景填充。
func _draw_backdrop() -> void:
	draw_texture_rect_region(STAGE_ART, Rect2(Vector2.ZERO, size), BACKDROP)


## 木桩取设计图中的原始外观，位置和闪白仍受实时事件控制。
func _draw_world() -> void:
	if not world.position.is_zero_approx():
		world.draw_texture_rect_region(STAGE_ART, Rect2(Vector2.ZERO, size), BACKDROP)
	if not dummy:
		return
	var flash := 0.0
	for event in _effects:
		if event["type"] == "闪白":
			flash = maxf(flash, (1.0 - _progress(event)) * float(event["strength"]) / 100.0)
	var top_left := _dummy_feet() - Vector2(72.5, 139.0)
	var tint := Color.WHITE.lerp(Color(2.8, 2.8, 2.8), flash)
	world.draw_texture_rect_region(STAGE_ART, Rect2(top_left, WOOD_TARGET.size), WOOD_TARGET, tint)


## 击退按推出时长走到目标距离，随后回位；不改变场景角色或战斗坐标。
func _dummy_feet() -> Vector2:
	var offset := 0.0
	for event in _effects:
		match event["type"]:
			"击退":
				offset += (1.0 - absf(2.0 * _progress(event) - 1.0)) * float(event["px"])
			"顿帧":
				offset += sin(_elapsed(event) * 160.0) * float(event["jitter"])
	return Vector2(size.x * TARGET_X + offset, TARGET_FEET_Y)


## 三种内置调试特效共用挂点、比例、偏移和速度。飞行槽从攻击方飞至挂点。
func _draw_effects() -> void:
	for event in _effects:
		if event["type"] != "特效":
			continue
		var progress := _progress(event)
		var anchor := String(event["anchor"])
		var target := anchor.begins_with("目标")
		if target and not dummy:
			continue
		var point := _dummy_feet() if target else Vector2(size.x * ACTOR_ORIGIN_X, ACTOR_FEET_Y)
		var height := -142.0 if anchor.ends_with("头顶") else (-75.0 if anchor.ends_with("身体") else 0.0)
		point += Vector2(float(event["offset_x"]), height + float(event["offset_y"]))
		if event["cue"] == "飞行":
			point = Vector2(size.x * ACTOR_ORIGIN_X, 201.0).lerp(point, progress)
		var radius := lerpf(20.0, 64.0, progress) * float(event["scale"])
		var tint := Color(1.0, 0.76, 0.43, 1.0 - progress)
		match event["asset"]:
			"冲击环":
				_overlay.draw_arc(point, radius, 0.0, TAU, 32, tint, 5.0, true)
			"挥砍弧光":
				_overlay.draw_arc(point, radius, -1.25, 1.08, 24, tint, 8.0, true)
			_:
				for i in 8:
					var direction := Vector2.from_angle(float(i) * TAU / 8.0 + progress * 0.7)
					_overlay.draw_line(point + direction * radius * 0.27, point + direction * radius, tint, 4.0, true)


## 返回单条效果的实际墙钟长度，击退含回程，特效由播放速率缩放。
func _seconds(event: Dictionary) -> float:
	match event["type"]:
		"击退":
			return maxf(0.001, float(event["ms"]) * 0.002)
		"特效":
			return 0.28 / float(event["speed"])
		_:
			return maxf(0.001, float(event["ms"]) / 1000.0)


## 剩余视觉反馈使用与时间轴独立的经过时间，拖动时间轴不会重复触发。
func _elapsed(event: Dictionary) -> float:
	return maxf(0.0, _age - float(event["start"]))


## 把当前经过时间归一化，供震屏衰减、闪白和击退共用。
func _progress(event: Dictionary) -> float:
	return clampf(_elapsed(event) / _seconds(event), 0.0, 1.0)


## 多个音效同刻可独立播放。预览工具使用自带测试音，正式战斗没有音频依赖。
func _play_sound(event: Dictionary) -> void:
	var volume := float(event["volume"]) / 100.0
	if volume <= 0.0:
		return
	var player := _audio[_next_voice]
	_next_voice = (_next_voice + 1) % _audio.size()
	player.stream = _streams[event["asset"]]
	player.volume_db = linear_to_db(volume * 0.42)
	player.play()


## 生成三种短试听音，避免给现有工程引入外部素材或运行时依赖。
func _create_sound(pitch: float) -> AudioStreamWAV:
	var sample_rate := 22050
	var pcm := PackedByteArray()
	pcm.resize(3308 * 2)
	for i in 3308:
		var t := float(i) / float(sample_rate)
		var envelope := minf(1.0, t * 1400.0) * exp(-t * 53.0)
		var sample := (sin(TAU * pitch * t) * 0.74 + sin(TAU * pitch * 2.95 * t) * 0.26) * envelope
		pcm.encode_s16(i * 2, int(sample * 28000.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.data = pcm
	return stream
