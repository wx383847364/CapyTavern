extends Control
## 酒馆和战斗共用的打击感时间轴。事件驱动本地演出，正式伤害与结算使用原场次事件。

const CharacterSpine := preload("res://scripts/character_spine.gd")
const PreviewStage := preload("res://scenes/ui/hit_feel_preview_stage.gd")
const SAVE_PATH := "user://hit_feel_debug_v1.cfg"
const DRAG_HOLD_MS := 2000
const DESIGN_SIZE := Vector2(1004, 832)
const HEADER_HEIGHT := 57
const TRACK_HEIGHT := 29
const TRACK_GUTTER := 127
const TRACK_PADDING := 9.0
const HIT_CASES := ["普通", "暴击", "击杀"]
const EFFECTS := {
	"顿帧": {"ms": ["冻结时长", 60.0, 0.0, 200.0, 10.0, "ms"], "jitter": ["抖动", 2.0, 0.0, 12.0, 1.0, "px"], "target_only": ["仅目标冻结", false]},
	"震屏": {"px": ["幅度", 5.0, 0.0, 20.0, 1.0, "px"], "ms": ["时长", 120.0, 0.0, 400.0, 10.0, "ms"]},
	"闪白": {"strength": ["强度", 70.0, 0.0, 100.0, 1.0, "%"], "ms": ["时长", 80.0, 0.0, 300.0, 10.0, "ms"]},
	"击退": {"px": ["距离", 16.0, 0.0, 64.0, 1.0, "px"], "ms": ["推出时长", 90.0, 0.0, 300.0, 10.0, "ms"]},
	"特效": {"cue": ["槽位", ["命中", "出手", "飞行"]], "asset": ["特效", ["命中火花", "挥砍弧光", "冲击环"]],
		"anchor": ["挂点", ["目标身体", "目标脚底", "目标头顶", "攻击方身体", "攻击方脚底", "攻击方头顶"]],
		"scale": ["缩放", 1.0, 0.2, 3.0, 0.1, "×"], "offset_x": ["横移", 0.0, -120.0, 120.0, 1.0, "px"],
		"offset_y": ["纵移", 0.0, -120.0, 120.0, 1.0, "px"], "speed": ["播放速率", 1.0, 0.2, 3.0, 0.1, "×"]},
	"音效": {"cue": ["槽位", ["命中", "出手", "飞行", "追加命中"]], "asset": ["音效", ["木击", "挥击", "重击"]],
		"volume": ["音量", 80.0, 0.0, 100.0, 1.0, "%"]},
}
const COLORS := {"顿帧": Color("e2b575"), "震屏": Color("8fd0b6"), "闪白": Color("b2bcef"),
	"击退": Color("e9a391"), "特效": Color("e9aa7a"), "音效": Color("9abfe6")}

var _window: PanelContainer
var _normal: StyleBoxFlat
var _highlight: StyleBoxFlat
var _header_fill: GradientTexture2D
var _timeline_fill: GradientTexture2D
var _reopen: Button
var _body: VBoxContainer
var _context: PopupMenu
var _collapsed := false
var _play_button: Button
var _prev: Button
var _next: Button
var _role_picker: OptionButton
var _action_picker: OptionButton
var _case_picker: OptionButton
var _frame_readout: Label
var _time_readout: Label
var _duration_readout: Label
var _result: Label
var _editor: VBoxContainer
var _stage: PreviewStage
var _scrub: HSlider
var _ruler: Control
var _rows: Dictionary[String, Control] = {}
var _range_styles: Dictionary[String, Array] = {}
var _switches: Dictionary[String, CheckBox] = {}
var _add_buttons: Dictionary[String, Button] = {}
var _markers: Array[Button] = []
var _actor: Node2D
var _frame_slot: Object
var _track: Object
var _actions: PackedStringArray = []
var _frames_ms: PackedInt32Array = []
var _role_rows: Dictionary
var _selected_role := ""
var _role := ""
var _spine: Dictionary
var _radius := 0.0
var _action := ""
var _case := 0
var _config := ConfigFile.new()
var _save_after := 0.0
var _events: Array[Dictionary] = []
var _enabled: Dictionary = {}
var _selected: Dictionary = {}
var _last_freeze_at := -1
var _duration := 0
var _time_ms := 0.0
var _next_event := 0
var _freeze_left := 0.0
var _playing := false
var _loop := false
var _loop_wait := 0.0
var _press_at := -1
var _press_point := Vector2.ZERO
var _last_point := Vector2.ZERO
var _dragging := false
var _event_dragging := false
var _pressed_marker: Button
var _ignore_button := false
var _positioned := false
var _held_time := -1


## 按确认的 1004×832 设计图组织原生控件。容器缩放保持整块界面比例。
func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_config.load(SAVE_PATH)
	_apply_button_theme()
	_window = PanelContainer.new()
	_window.name = "HitFeelWindow"
	_window.mouse_force_pass_scroll_events = false
	_window.custom_minimum_size.x = DESIGN_SIZE.x
	_normal = _box(Color("1b1714"), Color("695039"), 15)
	_highlight = _normal.duplicate() as StyleBoxFlat
	_highlight.border_color = Color("ffe197")
	_highlight.shadow_color = Color("dfaf7780")
	_highlight.shadow_size = 5
	_window.add_theme_stylebox_override("panel", _normal)
	# 确认图的顶栏渐变沿 110° 方向，在宽度约六成处进入纯底色。
	_header_fill = _gradient(Color("33261c"), Color("221b16"), Vector2(0.633, 0.013))
	_timeline_fill = _gradient(Color("241e19"), Color("1b1714"), Vector2.DOWN)
	_window.draw.connect(_draw_window)
	add_child(_window)

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 0)
	_window.add_child(content)
	_build_header(content)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 0)
	content.add_child(_body)
	_stage = PreviewStage.new()
	_stage.name = "HitFeelPreviewStage"
	_body.add_child(_stage)
	_frame_readout = _stage.frame_name
	_result = _label(_stage, "")
	_result.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_result.offset_left = -410.0
	_result.offset_right = -15.0
	_result.offset_top = 15.0
	_result.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_result.add_theme_font_size_override("font_size", 12)
	_result.add_theme_color_override("font_color", Color("e6d1b6"))
	_result.add_theme_color_override("font_shadow_color", Color("17100b"))
	_result.add_theme_constant_override("shadow_offset_y", 2)
	_result.hide()
	_build_timeline(_body)
	_build_context_menu()
	_window.hide()
	resized.connect(_place_window)
	_window.resized.connect(_place_window)
	_choose_case(0)
	set_process(false)


## 顶栏与批准图一样只有角色、动作、命中档和收起入口。
func _build_header(content: VBoxContainer) -> void:
	var shell := PanelContainer.new()
	shell.custom_minimum_size.y = HEADER_HEIGHT
	var header_box := _box(Color.TRANSPARENT, Color("463a2e"), 0, Vector2(18, 12))
	header_box.set_border_width_all(0)
	header_box.border_width_bottom = 1
	shell.add_theme_stylebox_override("panel", header_box)
	content.add_child(shell)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	shell.add_child(header)
	var title := _label(header, "打击感调试")
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_font_override("font", theme.get_font("font", "HitFeelHeading"))
	title.add_theme_color_override("font_color", Color("f7cc8d"))
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	title.tooltip_text = "左键长按 2 秒拖动"
	_caption(header, "Spine 角色")
	_role_picker = _picker(header, 70)
	_role_picker.name = "SpineRoleList"
	_role_picker.allow_reselect = true
	_role_picker.item_selected.connect(_on_role_picked)
	_caption(header, "动作")
	_action_picker = _picker(header, 84)
	_action_picker.item_selected.connect(_on_action_picked)
	_caption(header, "命中档")
	_case_picker = _picker(header, 70)
	for option: String in HIT_CASES:
		_case_picker.add_item(option)
	_case_picker.item_selected.connect(_on_case_picked)
	var fold := MarginContainer.new()
	fold.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fold.add_theme_constant_override("margin_left", 5)
	header.add_child(fold)
	_reopen = _button(fold, "收起", _collapse)
	_reopen.custom_minimum_size.x = 50
	_reopen.name = "FoldHitFeel"
	_reopen.add_theme_stylebox_override("normal", _box(Color.TRANSPARENT, Color("594733"), 7, Vector2(10, 4)))
	_reopen.tooltip_text = "按 Esc 关闭面板"


## 演出区下方的节奏是播放控制、轨道列表、选中事件三段。
func _build_timeline(body: VBoxContainer) -> void:
	var surface := PanelContainer.new()
	var surface_box := _box(Color.TRANSPARENT, Color.TRANSPARENT, 0, Vector2(18, 15))
	surface_box.content_margin_bottom = 16.0
	surface.add_theme_stylebox_override("panel", surface_box)
	body.add_child(surface)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 0)
	surface.add_child(content)
	var transport := HBoxContainer.new()
	transport.add_theme_constant_override("separation", 6)
	content.add_child(transport)
	var title := _label(transport, "动作时间轴")
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_font_override("font", theme.get_font("font", "HitFeelHeading"))
	title.size_flags_vertical = SIZE_SHRINK_CENTER
	var time_gap := Control.new()
	time_gap.custom_minimum_size.x = 3
	transport.add_child(time_gap)
	_time_readout = _caption(transport, "0.000")
	_time_readout.add_theme_font_size_override("font_size", 13)
	_time_readout.add_theme_font_override("font", theme.get_font("bold", "HitFeelMono"))
	_time_readout.add_theme_color_override("font_color", Color("f7cc8d"))
	_duration_readout = _caption(transport, "/ 0.000 s")
	_duration_readout.add_theme_font_size_override("font_size", 13)
	_duration_readout.add_theme_font_override("font", theme.get_font("font", "HitFeelMono"))
	_duration_readout.size_flags_horizontal = SIZE_EXPAND_FILL
	_prev = _button(transport, "‹", _step_frame.bind(-1))
	_prev.tooltip_text = "上一帧"
	_prev.custom_minimum_size.x = 36
	_play_button = _button(transport, "播放", _toggle_play)
	_play_button.custom_minimum_size.x = 50
	_play_button.add_theme_stylebox_override("normal", _box(Color("745535"), Color("594733"), 7))
	_next = _button(transport, "›", _step_frame.bind(1))
	_next.tooltip_text = "下一帧"
	_next.custom_minimum_size.x = 36
	var gap := Control.new()
	gap.custom_minimum_size.y = 8
	content.add_child(gap)
	_build_tracks(content)
	var inspector_gap := Control.new()
	inspector_gap.custom_minimum_size.y = 12
	content.add_child(inspector_gap)
	var inspector := PanelContainer.new()
	inspector.custom_minimum_size.y = 108
	inspector.add_theme_stylebox_override("panel", _box(Color("241e19"), Color("4b3b2e"), 8, Vector2(12, 10)))
	content.add_child(inspector)
	_editor = VBoxContainer.new()
	_editor.add_theme_constant_override("separation", 9)
	inspector.add_child(_editor)


## 六轨共用原图的 127 像素轨道栏、29 像素行高和时间长度。
func _build_tracks(content: VBoxContainer) -> void:
	var plate := PanelContainer.new()
	plate.add_theme_stylebox_override("panel", _box(Color("171511"), Color("4d4134"), 8))
	content.add_child(plate)
	var timeline := VBoxContainer.new()
	timeline.add_theme_constant_override("separation", 0)
	plate.add_child(timeline)
	var top := HBoxContainer.new()
	top.custom_minimum_size.y = 41
	top.add_theme_constant_override("separation", 0)
	timeline.add_child(top)
	var ruler_background := _box(Color("241e18"), Color.TRANSPARENT, 0)
	ruler_background.corner_radius_top_left = 7
	ruler_background.corner_radius_top_right = 7
	# 标尺和轨道之间以整行分隔，左右两栏在同一基线上。
	top.draw.connect(func() -> void:
		top.draw_style_box(ruler_background, Rect2(Vector2.ZERO, top.size))
	)
	var head_panel := MarginContainer.new()
	head_panel.custom_minimum_size.x = TRACK_GUTTER
	head_panel.add_theme_constant_override("margin_left", 12)
	top.add_child(head_panel)
	_caption(head_panel, "轨道")
	var seek_column := VBoxContainer.new()
	seek_column.add_theme_constant_override("separation", 0)
	seek_column.size_flags_horizontal = SIZE_EXPAND_FILL
	top.add_child(seek_column)
	_ruler = Control.new()
	_ruler.custom_minimum_size.y = 21
	_ruler.mouse_filter = Control.MOUSE_FILTER_IGNORE
	seek_column.add_child(_ruler)
	_ruler.draw.connect(_draw_ruler)
	_ruler.resized.connect(_ruler.queue_redraw)
	_scrub = HSlider.new()
	_scrub.name = "SpinePlayhead"
	_scrub.custom_minimum_size.y = 18
	_scrub.focus_mode = Control.FOCUS_NONE
	_scrub.scrollable = false
	_scrub.step = 1.0
	_scrub.value_changed.connect(_scrub_to)
	var scrub_inset := MarginContainer.new()
	# 滑块中心内缩半个图标，再补两像素使它与标尺和事件共用起止坐标。
	scrub_inset.add_theme_constant_override("margin_left", 2)
	scrub_inset.add_theme_constant_override("margin_right", 2)
	seek_column.add_child(scrub_inset)
	scrub_inset.add_child(_scrub)
	for type: String in EFFECTS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 0)
		timeline.add_child(row)
		var outer := MarginContainer.new()
		outer.custom_minimum_size.x = TRACK_GUTTER
		outer.add_theme_constant_override("margin_left", 9)
		outer.add_theme_constant_override("margin_right", 9)
		row.add_child(outer)
		var head := HBoxContainer.new()
		outer.add_child(head)
		var check := CheckBox.new()
		check.text = type
		check.focus_mode = Control.FOCUS_NONE
		check.tooltip_text = "启用" + type
		check.add_theme_font_size_override("font_size", 12)
		check.add_theme_constant_override("h_separation", 8)
		for state: String in ["font_color", "font_pressed_color", "font_hover_color", "font_hover_pressed_color"]:
			check.add_theme_color_override(state, COLORS[type])
		check.add_theme_icon_override("checked", _track_icon(COLORS[type], true))
		check.add_theme_icon_override("unchecked", _track_icon(COLORS[type], false))
		check.size_flags_horizontal = SIZE_EXPAND_FILL
		check.pressed.connect(_toggle_track.bind(type))
		head.add_child(check)
		_switches[type] = check
		var add := _button(head, "+", _add_event.bind(type))
		add.name = "Add" + type
		add.tooltip_text = "在当前时间添加" + type
		add.theme_type_variation = &"HitFeelTrackAdd"
		add.add_theme_font_size_override("font_size", 15)
		add.custom_minimum_size = Vector2(23, 21)
		add.size_flags_vertical = SIZE_SHRINK_CENTER
		_add_buttons[type] = add
		var lane := Control.new()
		lane.custom_minimum_size.y = TRACK_HEIGHT
		lane.size_flags_horizontal = SIZE_EXPAND_FILL
		lane.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(lane)
		_rows[type] = lane
		lane.draw.connect(_draw_lane.bind(type))
		lane.resized.connect(_refresh_track_geometry)
		# 背景、选中底色和横向分隔覆盖整行，末尾用外框闭合。
		row.draw.connect(_draw_track_row.bind(row, type))


## 主视图依照原图，演出区的右键菜单保留木桩、单次与循环等旧操作。
func _build_context_menu() -> void:
	_context = PopupMenu.new()
	_context.name = "HitFeelContext"
	_context.theme = theme
	_context.add_item("收木桩", 0)
	_context.add_item("单次出手", 1)
	_context.add_check_item("循环出手", 2)
	_context.add_separator()
	_context.add_item("关闭面板", 3)
	_context.id_pressed.connect(_on_context_action)
	add_child(_context)


## 从右键菜单调用原来的试打操作。
func _on_context_action(id: int) -> void:
	match id:
		0: _toggle_dummy()
		1: _play_action()
		2: _toggle_loop()
		3: _close()


## 用正式加载器识别可预览的职业，职业顺序和设计稿一致，跟随选项放在末尾。
func configure_roles(roles: Dictionary) -> void:
	_role_rows = roles
	_role_picker.clear()
	for id: String in _role_rows:
		var row: Dictionary = _role_rows[id]
		var spine: Dictionary = row.get("spine", {})
		var path := String(spine.get("asset_path", ""))
		if CharacterSpine.has_sequence_files(id, path):
			_role_picker.add_item(String(row.get("name", id)))
			_role_picker.set_item_metadata(_role_picker.item_count - 1, id)
	_role_picker.add_item("跟随当前")
	_role_picker.set_item_metadata(_role_picker.item_count - 1, "")
	_update_controls()


## 下拉选中的角色下一帧接收场景同步。
func _on_role_picked(index: int) -> void:
	_selected_role = String(_role_picker.get_item_metadata(index))
	_update_controls()


## 动作下拉依然只列真实 Spine 动作。
func _on_action_picked(index: int) -> void:
	_choose_action(_action_picker.get_item_text(index))


## 命中档仍沿用普通、暴击、击杀。
func _on_case_picked(index: int) -> void:
	_choose_case(index)


## 跟随当前角色或手选职业，均读取场景同一份配表和本机覆盖。
func set_scene_target(role: String, caption: String, spine: Dictionary, radius: float, overrides: Dictionary = {}) -> void:
	var preview_role := _selected_role if not _selected_role.is_empty() else role
	if preview_role.is_empty():
		# 空队伍也能直接演示，默认使用设计稿的第一个可用职业。
		preview_role = String(_role_picker.get_item_metadata(0))
	if preview_role == role:
		_set_target(role, caption, spine, radius)
		return
	var row: Dictionary = _role_rows.get(preview_role, {})
	var preview_spine: Dictionary = overrides.get(preview_role, row.get("spine", {}))
	_set_target(preview_role, String(row.get("name", preview_role)), preview_spine, radius)


## 当前角色始终经共享加载器建立轨道；换角色按实际拥有的动作重建编辑器。
func _set_target(role: String, caption: String, spine: Dictionary, radius: float = 0.0) -> void:
	if _role == role and _spine == spine and _radius == radius:
		return
	# 场景切角可能发生在拖事件期间，先将编辑归到原角色和动作。
	_end_drag()
	_role = role
	_spine = spine
	_radius = radius
	_pause_motion()
	_stage.set_actor(null)
	_frame_slot = null
	_track = null
	if is_instance_valid(_actor):
		_actor.hide()
		_actor.queue_free()
		_actor = null
	_actions.clear()
	if not _role.is_empty():
		_actor = CharacterSpine.create(_role, spine)
	if _actor != null:
		var skeleton: Object = _actor.call("get_skeleton")
		_frame_slot = skeleton.call("find_slot", "frame")
		# 固定脚点，按设计里的战士姿势校准放大倍率。极端调参仍受舞台高度约束。
		var height := absf(float(CharacterSpine.HEAD_TOP.get(_role, -600.0)))
		_actor.scale = Vector2.ONE * minf(CharacterSpine.display_scale(_role, _radius, spine) * 1.85, 275.0 / height)
		_stage.set_actor(_actor)
		var resource: Resource = _actor.call("get_skeleton_data_res")
		for animation: Object in resource.call("get_animations"):
			if animation != null:
				_actions.append(String(animation.call("get_name")))
	var preferred := String(spine.get("attack_animation", "attack"))
	if not _actions.has(preferred):
		preferred = "cast" if _actions.has("cast") else ""
	_action = preferred if not preferred.is_empty() else (_actions[0] if not _actions.is_empty() else "")
	_action_picker.tooltip_text = "当前无角色" if caption.is_empty() else "%s · 序列帧 Spine\n%s" % [
		caption, String(spine.get("asset_path", ""))
	]
	_rebuild_actions()
	_setup_action()


## 收起保留同一会话和顶栏。
func is_session_open() -> bool:
	return _window.visible


## 开启会话时显示木桩。已打开时恢复演出区并保留拖动位置。
func open_panel() -> void:
	if not is_session_open():
		_stage.dummy = true
		_stage.clear_effects()
	_window.show()
	_collapsed = false
	_body.show()
	_reopen.text = "收起"
	_update_controls()
	_apply_layout.call_deferred()
	set_process(true)


## 仅折叠面板主体，暂停播放并保持原来的停靠位置、当前时间和事件。
func _collapse() -> void:
	_end_drag()
	_pause_motion()
	_collapsed = not _collapsed
	_body.visible = not _collapsed
	_reopen.text = "展开" if _collapsed else "收起"
	_apply_layout.call_deferred()


## 关闭释放本次试打角色和演出效果，并保存编排。
func _close() -> void:
	_end_drag()
	_context.hide()
	_window.hide()
	_stage.dummy = false
	_selected_role = ""
	_set_target("", "", {})
	_pause_motion()
	_save()
	set_process(false)


## 数字输入和下拉菜单获得焦点时优先接收键盘。
func owns_keyboard() -> bool:
	var focused := get_viewport().gui_get_focus_owner()
	return _window.visible and focused != null and _window.is_ancestor_of(focused)


## 预览浮窗和展开按钮的可见范围阻挡游戏点击。
func covers_point(point: Vector2) -> bool:
	return _dragging or _event_dragging or (_window.visible and _window.get_global_rect().has_point(point)) \
		or (_reopen.visible and _reopen.get_global_rect().has_point(point))


## 短按交给 GUI；横向先拖动则移动事件，长按满两秒则移动整窗。
func capture_before_gui(event: InputEvent) -> bool:
	if not _window.visible:
		return false
	if event.is_action_pressed("cancel_layer") and not owns_keyboard() and not _context.visible:
		_close()
		return true
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed and covers_point(event.position):
		_end_drag()
		_context.set_item_text(0, "收木桩" if _stage.dummy else "刷木桩")
		_context.set_item_disabled(1, _duration == 0)
		_context.set_item_disabled(2, _duration == 0)
		_context.set_item_checked(2, _loop)
		_context.popup(Rect2i(Vector2i(event.position), Vector2i.ZERO))
		return true
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and covers_point(event.position):
			_ignore_button = false
			_press_at = Time.get_ticks_msec()
			_press_point = event.position
			_last_point = event.position
			_held_time = roundi(_time_ms) if not _collapsed and _scrub.get_global_rect().has_point(event.position) else -1
			for marker in _markers:
				if not _collapsed and marker.get_global_rect().has_point(event.position):
					_pressed_marker = marker
					break
		elif not event.pressed:
			_end_drag()
		# GUI 必须收到松手，才可结束按钮或滑条本身的按压状态。
		return false
	if event is InputEventMouseMotion and _press_at >= 0:
		if _dragging:
			_window.position += event.position - _last_point
			_last_point = event.position
			_place_window()
			return true
		if _pressed_marker != null and (_event_dragging or absf(event.position.x - _press_point.x) > 7.0):
			if not _event_dragging:
				_pause_motion()
				_selected = _pressed_marker.get_meta("event")
				_event_dragging = true
				_ignore_button = true
			var lane: Control = _rows[_selected["type"]]
			var lane_point: Vector2 = lane.get_global_transform().affine_inverse() * event.position
			var fraction := (lane_point.x - TRACK_PADDING) / _track_width(lane)
			if _move_event(roundi(fraction * _duration)):
				_seek_to(_selected["at"])
				_refresh_track_geometry()
			return true
		if event.position.distance_to(_press_point) > 7.0:
			_end_drag()
	return false


## 工具按独立时钟推进演出，并防抖保存快速连续的拖动和输入。
func _process(delta: float) -> void:
	if _press_at >= 0 and not _dragging and not _event_dragging and Time.get_ticks_msec() - _press_at >= DRAG_HOLD_MS:
		_dragging = true
		_ignore_button = true
		_positioned = true
		if _held_time >= 0:
			_seek_to(_held_time)
		_window.add_theme_stylebox_override("panel", _highlight)
	if _save_after > 0.0:
		_save_after -= delta
		if _save_after <= 0.0:
			_save()
	if _window.visible and not _collapsed:
		_advance_timeline(delta)


## 失焦取消拖动并保留停靠位置。
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and is_instance_valid(_window):
		_end_drag()


## 离开场景前保存尚未落盘的本机参数。
func _exit_tree() -> void:
	if _save_after > 0.0:
		_save()


## 完成手势后保持按钮的释放事件，随后才重建可能刚被拖动的事件标记。
func _end_drag() -> void:
	_press_at = -1
	_pressed_marker = null
	_held_time = -1
	if _dragging:
		_dragging = false
		_window.add_theme_stylebox_override("panel", _normal)
	if _event_dragging:
		_event_dragging = false
		_store_timeline()
		_rebuild_markers.call_deferred()
		_rebuild_editor.call_deferred()


## 内容换行或折叠后收紧外盒，整体缩放而不拉伸内部控件。
func _apply_layout() -> void:
	_window.reset_size()
	_window.queue_redraw()
	_place_window()


## 以设计图尺寸居中铺排，窄画面整体等比缩小，拖动时只改变浮窗位置。
func _place_window() -> void:
	if not is_instance_valid(_window):
		return
	var full_size := Vector2(_window.size.x, maxf(DESIGN_SIZE.y, _window.size.y))
	var fit := minf((size.x - 24.0) / full_size.x, (size.y - 28.0) / full_size.y)
	_window.scale = Vector2.ONE * maxf(0.15, fit)
	if not _positioned:
		_window.position = (size - full_size * _window.scale) * 0.5
	var shown := _window.size * _window.scale
	_window.position = _window.position.clamp(Vector2(5, 5), (size - shown - Vector2(5, 5)).max(Vector2(5, 5)))


## 标头用斜向渐变，时间轴用纵向渐变，两者随面板尺寸缩放。
func _gradient(start: Color, finish: Color, direction: Vector2) -> GradientTexture2D:
	var ramp := Gradient.new()
	ramp.colors = PackedColorArray([start, finish])
	var texture := GradientTexture2D.new()
	texture.gradient = ramp
	texture.fill_from = Vector2.ZERO
	texture.fill_to = direction
	return texture


## 只填充外框以内的圆角区域，顶栏收起时仍保留完整圆角。
func _draw_window() -> void:
	var interior := _window.size - Vector2(2, 2)
	_draw_surface(Rect2(Vector2.ONE, Vector2(interior.x, HEADER_HEIGHT)), _header_fill, true, _collapsed)
	if not _collapsed:
		var timeline_y := HEADER_HEIGHT + PreviewStage.BACKDROP.size.y
		if interior.y > timeline_y:
			_draw_surface(Rect2(Vector2(1, 1 + timeline_y), Vector2(interior.x, interior.y - timeline_y)), _timeline_fill, false, true)


## 圆角由对应的内侧四分之一圆生成，中间两条边贴合演出区。
func _draw_surface(rect: Rect2, fill: Texture2D, round_top: bool, round_bottom: bool) -> void:
	const RADIUS := 14.0
	var corners := [Vector2(rect.end.x, rect.position.y), rect.end,
		Vector2(rect.position.x, rect.end.y), rect.position]
	var points := PackedVector2Array()
	var uv := PackedVector2Array()
	for i in corners.size():
		var corner: Vector2 = corners[i]
		var angle := (float(i) - 1.0) * TAU / 4.0
		if (round_top if i == 0 or i == 3 else round_bottom):
			var center := corner - Vector2.from_angle(angle + PI / 4.0).sign() * RADIUS
			for step in range(9):
				points.append(center + Vector2.from_angle(angle + step * TAU / 32.0) * RADIUS)
		else:
			points.append(corner)
	for point in points:
		uv.append((point - rect.position) / rect.size)
	_window.draw_colored_polygon(points, Color.WHITE, uv, fill)


## 使用设计图的描边、圆角和内边距。未指定内边距时由描边给出自然最小尺寸。
func _box(fill: Color, stroke: Color, radius: int, padding: Vector2 = Vector2(-1, -1)) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = stroke
	box.set_border_width_all(1)
	box.set_corner_radius_all(radius)
	if padding.x >= 0.0:
		box.content_margin_left = padding.x
		box.content_margin_right = padding.x
		box.content_margin_top = padding.y
		box.content_margin_bottom = padding.y
	return box


## 调试窗翻译确认稿的排版和控件颜色，外层缩放不会改变下拉框与时间轴比例。
func _apply_button_theme() -> void:
	var inherited := get_parent() as Control
	theme = inherited.theme.duplicate() as Theme
	# macOS 上与设计稿采用同一系统中文字体，Web 继续用包内中文字库。
	if OS.has_feature("macos"):
		var system := SystemFont.new()
		system.font_names = PackedStringArray(["PingFang SC", "Hiragino Sans GB"])
		theme.default_font = system
	theme.default_font_size = 14
	var heading := FontVariation.new()
	heading.base_font = theme.default_font
	heading.variation_embolden = 0.65
	theme.set_font("font", "HitFeelHeading", heading)
	var mono := FontVariation.new()
	mono.base_font = ThemeDB.get_default_theme().get_font("mono_font", "RichTextLabel")
	mono.spacing_glyph = 1
	theme.set_font("font", "HitFeelMono", mono)
	var bold_mono := FontVariation.new()
	bold_mono.base_font = mono.base_font
	bold_mono.spacing_glyph = mono.spacing_glyph
	bold_mono.variation_embolden = 0.55
	theme.set_font("bold", "HitFeelMono", bold_mono)
	var control_font := FontVariation.new()
	control_font.base_font = theme.default_font
	control_font.variation_embolden = 0.25
	theme.set_font("font", "Button", control_font)
	theme.set_font("font", "OptionButton", control_font)
	theme.set_type_variation("HitFeelTrackAdd", "Button")
	var fills := {"normal": "2c251e", "hover": "332920", "pressed": "735531", "disabled": "211c17"}
	for state: String in fills:
		var stroke := Color("b99164") if state == "hover" else Color("594733")
		var box := _box(Color(fills[state]), stroke, 7, Vector2(10, 4))
		theme.set_stylebox(state, "Button", box)
		theme.set_stylebox(state, "OptionButton", box)
		theme.set_stylebox(state, "HitFeelTrackAdd", _box(Color(fills[state]), stroke, 7, Vector2.ZERO))
		theme.set_stylebox(state, "CheckBox", StyleBoxEmpty.new())
	theme.set_color("font_color", "Button", Color("f3e8d8"))
	theme.set_color("font_color", "OptionButton", Color("f3e8d8"))
	theme.set_constant("modulate_arrow", "OptionButton", 1)
	theme.set_color("font_color", "Label", Color("f3e8d8"))
	theme.set_stylebox("panel", "PopupMenu", _box(Color("2c251e"), Color("594733"), 7, Vector2(5, 5)))
	theme.set_stylebox("hover", "PopupMenu", _box(Color("483726"), Color.TRANSPARENT, 4))
	theme.set_color("font_color", "PopupMenu", Color("f3e8d8"))
	theme.set_color("font_hover_color", "PopupMenu", Color("fff2d9"))
	theme.set_stylebox("normal", "LineEdit", _box(Color("191511"), Color("594733"), 7, Vector2(6, 2)))
	theme.set_stylebox("focus", "LineEdit", _box(Color("191511"), Color("b99164"), 7, Vector2(6, 2)))
	var rail := _box(Color("342f28"), Color("756d64"), 4)
	rail.content_margin_top = 4.0
	rail.content_margin_bottom = 4.0
	var filled := rail.duplicate() as StyleBoxFlat
	filled.bg_color = Color("f7cc8d")
	filled.border_color = Color("c3a67a")
	theme.set_stylebox("slider", "HSlider", rail)
	theme.set_stylebox("grabber_area", "HSlider", filled)
	theme.set_stylebox("grabber_area_highlight", "HSlider", filled)
	var knob := _slider_icon()
	for state: String in ["grabber", "grabber_highlight", "grabber_disabled"]:
		theme.set_icon(state, "HSlider", knob)
	for type: String in COLORS:
		var tint: Color = COLORS[type]
		_range_styles[type] = [
			_box(Color(tint, 0.35), Color.TRANSPARENT, 3),
			_box(Color(tint, 0.14), Color.TRANSPARENT, 3),
		]


## 缩放后仍保留设计图的 14 像素圆形播放头。
func _slider_icon() -> ImageTexture:
	var icon := Image.create_empty(14, 14, false, Image.FORMAT_RGBA8)
	for y in 14:
		for x in 14:
			if Vector2(x, y).distance_to(Vector2(6.5, 6.5)) <= 6.8:
				icon.set_pixel(x, y, Color("f7cc8d"))
	return ImageTexture.create_from_image(icon)


## 绘制调试复选框的小方框和选中勾，轨道与参数区可使用各自的底色。
func _track_icon(tint: Color, checked: bool, empty_color: Color = Color("4b3e32")) -> ImageTexture:
	var icon := Image.create_empty(13, 13, false, Image.FORMAT_RGBA8)
	icon.fill_rect(Rect2i(1, 1, 11, 11), tint if checked else empty_color)
	if checked:
		for point in [Vector2i(3,6), Vector2i(4,7), Vector2i(5,8), Vector2i(6,7), Vector2i(7,6), Vector2i(8,5), Vector2i(9,4)]:
			icon.set_pixelv(point, Color("25201c"))
			icon.set_pixelv(point + Vector2i(0, 1), Color("25201c"))
	return ImageTexture.create_from_image(icon)


## 同一行的选择器为 32 像素高，保持角色、动作和命中档的固定对齐。
func _picker(parent: Node, width: float) -> OptionButton:
	var picker := OptionButton.new()
	picker.custom_minimum_size = Vector2(width, 32)
	picker.fit_to_longest_item = false
	picker.focus_mode = Control.FOCUS_NONE
	picker.action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
	var popup := picker.get_popup()
	popup.theme = theme
	popup.about_to_popup.connect(_on_picker_popup.bind(popup))
	parent.add_child(picker)
	return picker


## 下拉菜单会接管鼠标释放，打开前结束面板长按；拖动结束时吞掉误开的菜单。
func _on_picker_popup(popup: PopupMenu) -> void:
	var dismiss := _ignore_button
	_end_drag()
	if dismiss:
		popup.hide.call_deferred()


## 设计稿的字段标签统一采用低对比棕白色，正文和动作值仍用主色。
func _caption(parent: Node, text: String) -> Label:
	var label := _label(parent, text)
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", Color("c0ae99"))
	label.size_flags_vertical = SIZE_SHRINK_CENTER
	return label


## 统一按钮的短按入口，拖动释放时吞掉该次按钮动作。
func _button(parent: Node, text: String, action: Callable) -> Button:
	var control := Button.new()
	control.text = text
	control.focus_mode = Control.FOCUS_NONE
	control.custom_minimum_size = Vector2(0, 32)
	# 延后判断控件意图，让面板内任意按钮都能作为长按起点。
	control.pressed.connect(func() -> void:
		if not _ignore_button:
			action.call()
		else:
			_update_controls()
	)
	parent.add_child(control)
	return control


## 标签沿用调试入口主题，文字本身不抢占鼠标。
func _label(parent: Node, text: String) -> Label:
	var label := Label.new()
	label.text = text
	parent.add_child(label)
	return label


## 清理旧控件后复用布局容器，避免重建后留下上一页的按钮。
func _clear(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()


## 始终使用骨架提供的动作集合，不生成占位动作。
func _rebuild_actions() -> void:
	_action_picker.clear()
	for action in _actions:
		_action_picker.add_item(action)
	_action_picker.disabled = _actions.is_empty()
	_update_controls()


## 换动作重新取源轨道、原始帧时刻和对应编排。
func _choose_action(action: String) -> void:
	if _action != action:
		_action = action
		_setup_action()
	else:
		_update_controls()


## 切换命中档不重建 Spine，同一角色和动作按档独立保存。
func _choose_case(index: int) -> void:
	_case = index
	_pause_motion()
	_load_timeline()
	_seek_to(0)
	_rebuild_markers()
	_rebuild_editor()
	_update_controls()


## 切换木桩只作用于演出区，清掉上一击尚在播放的反馈。
func _toggle_dummy() -> void:
	_stage.dummy = not _stage.dummy
	_stage.clear_effects()
	_result.text = "木桩就绪" if _stage.dummy else "最近事件 · —"
	_update_controls()


## 对同一动作连续走完整条时间轴，中间留出间隔供对照。
func _toggle_loop() -> void:
	if _loop:
		_pause_motion()
	else:
		_play_action()
		_loop = _playing
	_update_controls()


## 所有时间轴命令均要求有效动作；角色选项仍可在空队伍下使用。
func _update_controls() -> void:
	_play_button.text = "暂停" if _playing or _loop else "播放"
	_play_button.disabled = _duration == 0
	_prev.disabled = _time_ms <= 0.0
	_next.disabled = _time_ms >= _duration
	_scrub.editable = _duration > 0
	_role_picker.tooltip_text = "跟随当前 · 可手选预览职业" if _selected_role.is_empty() else "手动选择 · 可切回跟随当前"
	for i in _role_picker.item_count:
		if _role_picker.get_item_metadata(i) == _role:
			_role_picker.select(i)
			break
	for i in _action_picker.item_count:
		if _action_picker.get_item_text(i) == _action:
			_action_picker.select(i)
			break
	_case_picker.select(_case)
	for type: String in EFFECTS:
		_add_buttons[type].disabled = _duration == 0
		_switches[type].disabled = _duration == 0
		_switches[type].set_pressed_no_signal(bool(_enabled.get(type, true)))


## 只调用共享 Spine 播放入口，进度条最大值取当前真实动作的源时长。
func _setup_action() -> void:
	_pause_motion()
	_duration = 0
	_frames_ms.clear()
	_track = null
	if _actor != null and not _action.is_empty():
		var seconds := CharacterSpine.animation_duration(_actor, _role, String(_spine["asset_path"]), _action)
		if seconds > 0.0:
			_track = CharacterSpine.play(_actor, _action, false)
			_frames_ms = CharacterSpine.frame_times_ms(_actor, _action)
			_duration = _frames_ms[-1]
	_scrub.max_value = maxi(1, _duration)
	_load_timeline()
	_seek_to(int(_selected.get("at", 0)))
	_rebuild_markers()
	_rebuild_editor()
	_update_controls()
	_ruler.queue_redraw()
	_apply_layout.call_deferred()
	_result.hide()


## 仅寻帧，无音效、伤害和特效副作用。下一次播放从此处重新向前触发。
func _scrub_to(value: float) -> void:
	_pause_motion()
	_seek_to(roundi(value))
	_update_controls()


## 通过同一 Spine 轨道应用源帧，并重新寻找该时间以后第一个事件。
func _seek_to(ms: int) -> void:
	_time_ms = clampi(ms, 0, _duration)
	if _track != null:
		CharacterSpine.seek(_actor, _track, _time_ms / 1000.0)
	_next_event = 0
	while _next_event < _events.size() and float(_events[_next_event]["at"]) < _time_ms:
		_next_event += 1
	_paint_playhead()


## 上一帧和下一帧按原始附件时间走，尾帧仍可从头重播。
func _step_frame(direction: int) -> void:
	var desired := 0 if direction < 0 else _duration
	if direction < 0:
		for i in range(_frames_ms.size() - 1, -1, -1):
			if _frames_ms[i] < _time_ms - 0.001:
				desired = _frames_ms[i]
				break
	else:
		for frame: int in _frames_ms:
			if frame > _time_ms + 0.001:
				desired = frame
				break
	_scrub_to(desired)


## 单次出手从第一帧重放，循环复用同一入口。
func _play_action() -> void:
	_pause_motion()
	_seek_to(0)
	_toggle_play()


## 余下时间从当前游标续播，播放结束后再次点击回到起点。
func _toggle_play() -> void:
	if _playing or _loop:
		_pause_motion()
	elif _track != null:
		if _time_ms >= _duration:
			_seek_to(0)
		_playing = true
		_advance_timeline(0.0)
	_update_controls()


## 暂停只停止本地时间轴和试听，并停在已显示的姿势。
func _pause_motion() -> void:
	_playing = false
	_loop = false
	_loop_wait = 0.0
	_freeze_left = 0.0
	_last_freeze_at = -1
	_stage.clear_effects()
	_update_controls()


## 播放跨过事件时按源时间分段推进；同一时刻的六轨可以并发触发一次。
func _advance_timeline(delta: float) -> void:
	if not _playing and not _loop:
		_stage.advance(delta)
		return
	var remaining := delta * 1000.0
	while _playing:
		var next_time := float(_duration)
		if _next_event < _events.size():
			var event := _events[_next_event]
			next_time = float(event["at"])
			if next_time <= _time_ms + 0.001:
				_next_event += 1
				if _enabled[event["type"]]:
					_trigger_event(event, true)
				continue
		# 同一时刻的全部事件已经启动，随后才暂停动作轨道。
		if _freeze_left > 0.0:
			var stopped := minf(remaining, _freeze_left)
			_freeze_left -= stopped
			remaining -= stopped
			_stage.advance(stopped / 1000.0)
			if _freeze_left > 0.0:
				break
		if _time_ms >= _duration:
			_playing = false
			_loop_wait = 0.34
			_update_controls()
			break
		if remaining <= 0.0:
			break
		var step := minf(remaining, next_time - _time_ms)
		CharacterSpine.advance(_actor, step / 1000.0)
		_stage.advance(step / 1000.0)
		_time_ms += step
		remaining -= step
	if _loop and not _playing:
		_loop_wait -= remaining / 1000.0
		if _loop_wait <= 0.0:
			_seek_to(0)
			_playing = true
			_update_controls()
	if remaining > 0.0:
		_stage.advance(remaining / 1000.0)
	_paint_playhead()


## 单项试听和时间轴播放共用同一个演出入口。
func _trigger_event(event: Dictionary, timeline: bool) -> void:
	_stage.trigger(event)
	var text := "%s · %d ms" % [event["type"], event["at"]]
	if event["type"] == "顿帧":
		_last_freeze_at = int(event["at"])
		var duration := int(event["ms"])
		var actor_ms := 0 if event["target_only"] else duration
		if timeline:
			_freeze_left = maxf(_freeze_left, float(actor_ms))
		text += " · 攻击方 %d ms · 受击方 %d ms" % [actor_ms, duration if _stage.dummy else 0]
	elif timeline and event["at"] == _last_freeze_at:
		# 同帧其他事件仍生效，但读数保留用于比较攻受双方的实际顿帧。
		return
	_result.text = text
	_result.show()


## 所有轨道使用同一横坐标和当前游标，帧名直接从运行时附件读取。
func _paint_playhead() -> void:
	_scrub.set_value_no_signal(roundi(_time_ms))
	_time_readout.text = "%.3f" % (_time_ms / 1000.0)
	_duration_readout.text = "/ %.3f s" % (float(_duration) / 1000.0)
	var name := ""
	if _frame_slot != null:
		var attachment: Object = _frame_slot.call("get_attachment")
		if attachment != null:
			name = String(attachment.call("get_attachment_name"))
	if _frame_readout.text != name:
		_frame_readout.text = name
	_prev.disabled = _time_ms <= 0.0
	_next.disabled = _time_ms >= _duration
	_ruler.queue_redraw()
	for lane: Control in _rows.values():
		lane.queue_redraw()


## 刻度与事件绘制保留与滑条拖柄相同的左右内边距。
func _track_width(lane: Control) -> float:
	return maxf(1.0, lane.size.x - TRACK_PADDING * 2.0)


## 原始动作时长生成比例刻度，短动作也保留起止两个读数。
func _draw_ruler() -> void:
	var font := theme.get_font("font", "HitFeelMono")
	var span := _track_width(_ruler)
	_ruler.draw_rect(Rect2(TRACK_PADDING, 20.0, span, 1.0), Color("594a39"))
	# 背后的竖线从拖柄中心延伸到首轨，允许 Slider 在上层接收拖动。
	var cursor_x := TRACK_PADDING + span * _time_ms / float(maxi(1, _duration))
	_ruler.draw_line(Vector2(cursor_x, 30.0), Vector2(cursor_x, 41.0), Color("e4b477"))
	var values := PackedInt32Array([0])
	if _duration > 0:
		var interval := 400 if _duration > 1000 else (200 if _duration > 600 else 100)
		for ms in range(interval, _duration - roundi(interval * 0.33), interval):
			values.append(ms)
		values.append(_duration)
	for ms: int in values:
		var label := "%.2f s" % (float(ms) / 1000.0)
		var x := TRACK_PADDING + span * float(ms) / float(maxi(1, _duration))
		var width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		x = clampf(x - width * 0.5, TRACK_PADDING, TRACK_PADDING + span - width)
		_ruler.draw_string(font, Vector2(x, 13),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("c0ae99"))


## 轨名栏和选中条纹对应设计图，横线从轨名一直连到时间轴右边。
func _draw_track_row(row: Control, type: String) -> void:
	var gutter := Color("241f19")
	if _selected.get("type") == type:
		var tint := gutter.lerp(COLORS[type], 0.13)
		var fade := PackedColorArray([tint, Color(tint, 0.0), Color(tint, 0.0), tint])
		var end := row.size.x * 0.43
		row.draw_polygon(PackedVector2Array([
			Vector2.ZERO, Vector2(end, 0.0),
			Vector2(end, row.size.y), Vector2(0.0, row.size.y),
		]), fade)
	else:
		row.draw_rect(Rect2(0.0, 0.0, TRACK_GUTTER, row.size.y), gutter)
	row.draw_rect(Rect2(0.0, 0.0, row.size.x, 1.0), Color("3a3228"))


## 本轨时长、光标与标记使用同一时间坐标；标记外圈显示当前选中事件。
func _draw_lane(type: String) -> void:
	var lane := _rows[type]
	var span := _track_width(lane)
	var divisor := float(maxi(1, _duration))
	var color: Color = COLORS[type]
	for i in 6:
		var x := TRACK_PADDING + span * float(i) / 5.0
		lane.draw_line(Vector2(x, 1), Vector2(x, lane.size.y), Color(1.0, 1.0, 1.0, 0.04), 1.0)
	var enabled := bool(_enabled.get(type, true))
	var range_style: StyleBoxFlat = _range_styles[type][0 if enabled else 1]
	for event in _events:
		if event["type"] != type or not event.has("ms") or float(event["ms"]) <= 0:
			continue
		var start := TRACK_PADDING + span * float(event["at"]) / divisor
		var width := span * minf(float(event["ms"]), _duration - float(event["at"])) / divisor
		if width > 0.0:
			lane.draw_style_box(range_style, Rect2(start, 6, width, 18))
	var cursor := TRACK_PADDING + span * _time_ms / divisor
	lane.draw_rect(Rect2(cursor, 0.0, 1.0, lane.size.y), Color("e4b477"))
	for event in _events:
		if event["type"] != type:
			continue
		var center := Vector2(TRACK_PADDING + span * float(event["at"]) / divisor, 15.0)
		var corners := PackedVector2Array([Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT])
		var selected := is_same(event, _selected)
		var diamond := PackedVector2Array()
		var halo := PackedVector2Array()
		for direction: Vector2 in corners:
			diamond.append(center + direction * 6.5)
			halo.append(center + direction * 10.0)
		if selected:
			lane.draw_colored_polygon(halo, Color(color, 0.38))
		lane.draw_colored_polygon(diamond, Color("fff4db") if selected else Color(color, 1.0 if enabled else 0.45))
		diamond.append(diamond[0])
		lane.draw_polyline(diamond, Color("171511"), 1.0, true)


## 位置或选中态变化后更新原有按钮，按住并拖动时不销毁鼠标捕获来源。
func _refresh_track_geometry() -> void:
	for marker: Button in _markers:
		var event: Dictionary = marker.get_meta("event")
		var lane: Control = marker.get_parent()
		marker.position = Vector2(TRACK_PADDING + _track_width(lane) * float(event["at"]) / maxi(1, _duration) - 11.0, 1.0)
		marker.tooltip_text = "%s · %d ms" % [event["type"], event["at"]]
	for lane: Control in _rows.values():
		lane.queue_redraw()
		lane.get_parent().queue_redraw()


## 透明按钮提供比图形更大的点击和拖动范围，图形由轨道统一绘制。
func _rebuild_markers() -> void:
	for marker: Button in _markers:
		marker.get_parent().remove_child(marker)
		marker.queue_free()
	_markers.clear()
	for event in _events:
		var lane := _rows[String(event["type"])]
		var marker := Button.new()
		marker.flat = true
		marker.focus_mode = Control.FOCUS_NONE
		marker.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		marker.custom_minimum_size = Vector2(22, TRACK_HEIGHT - 2)
		marker.set_meta("event", event)
		marker.pressed.connect(_select_event.bind(event))
		lane.add_child(marker)
		marker.size = marker.custom_minimum_size
		_markers.append(marker)
	_refresh_track_geometry()


## 点选只定位和编辑；播放事件需要播放或单独试听。
func _select_event(event: Dictionary) -> void:
	if _ignore_button:
		return
	_selected = event
	_scrub_to(int(event["at"]))
	_refresh_track_geometry()
	_rebuild_editor()


## 同轨同时刻已有事件时直接选中；同一帧仍可叠加不同轨道。
func _add_event(type: String) -> void:
	var at := roundi(_time_ms)
	for event in _events:
		if event["type"] == type and event["at"] == at:
			_select_event(event)
			return
	var added := _new_event(type, at)
	_events.append(added)
	_events.sort_custom(_event_before)
	_rebuild_markers()
	_select_event(added)
	_store_timeline()


## 移动时间时拒绝覆盖同轨标记，保持源事件属性和所选引用。
func _move_event(target: int) -> bool:
	var at := clampi(target, 0, _duration)
	for other in _events:
		if not is_same(other, _selected) and other["type"] == _selected["type"] and other["at"] == at:
			return false
	_selected["at"] = at
	_events.sort_custom(_event_before)
	return true


## 单轨开关跟随当前命中档，禁用时仍保留已编排的事件。
func _toggle_track(type: String) -> void:
	if not _ignore_button:
		_enabled[type] = _switches[type].button_pressed
		_store_timeline()
		_rebuild_editor()
	_switches[type].set_pressed_no_signal(bool(_enabled[type]))
	_refresh_track_geometry()


## 选中事件的标题和操作在上，参数名和数值在下，保持参考图的两段布局。
func _rebuild_editor() -> void:
	_clear(_editor)
	if _selected.is_empty():
		_caption(_editor, "点选轨道上的标记编辑，或按「＋」在播放头添加事件")
		_apply_layout.call_deferred()
		return
	var type := String(_selected["type"])
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	_editor.add_child(header)
	var caption := _label(header, type + "事件")
	caption.add_theme_color_override("font_color", COLORS[type])
	caption.add_theme_font_override("font", theme.get_font("font", "HitFeelHeading"))
	caption.size_flags_horizontal = SIZE_EXPAND_FILL
	caption.size_flags_vertical = SIZE_SHRINK_CENTER
	if type != "特效" and type != "音效":
		_compact_button(header, "轻击", _apply_preset.bind(0.67))
		_compact_button(header, "重击", _apply_preset.bind(1.5))
	var preview := _compact_button(header, "试听" if type == "音效" else "预览本项", _preview_event)
	preview.add_theme_stylebox_override("normal", _box(Color("735531"), Color("967347"), 7, Vector2(8, 3)))
	preview.disabled = not _enabled[type]
	_compact_button(header, "恢复本项", _apply_preset.bind(1.0))
	var remove := _compact_button(header, "删除", _remove_selected)
	remove.flat = true
	remove.add_theme_color_override("font_color", Color("e6a997"))
	var fields := HFlowContainer.new()
	fields.add_theme_constant_override("h_separation", 14)
	_editor.add_child(fields)
	_editor_field(fields, "at", ["触发时间", 0.0, 0.0, float(_duration), 1.0, "ms"])
	for key: String in EFFECTS[type]:
		_editor_field(fields, key, EFFECTS[type][key])
	_apply_layout.call_deferred()


## 小按钮与 27 像素高的选中事件工具栏对齐。
func _compact_button(parent: Node, text: String, action: Callable) -> Button:
	var control := _button(parent, text, action)
	control.add_theme_font_size_override("font_size", 12)
	control.custom_minimum_size = Vector2(42 if text.length() == 2 else 66, 27)
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var style := theme.get_stylebox(state, "Button").duplicate() as StyleBoxFlat
		style.content_margin_left = 8.0
		style.content_margin_right = 8.0
		style.content_margin_top = 3.0
		style.content_margin_bottom = 3.0
		control.add_theme_stylebox_override(state, style)
	return control


## 标签在上、文本框和单位在下，下拉与复选仍保留真实输入逻辑。
func _editor_field(fields: HFlowContainer, key: String, field: Array) -> void:
	if field[1] is bool:
		var check := CheckBox.new()
		check.text = field[0]
		check.focus_mode = Control.FOCUS_NONE
		check.add_theme_font_size_override("font_size", 12)
		check.add_theme_icon_override("checked", _track_icon(Color("f7cc8d"), true))
		check.add_theme_icon_override("unchecked", _track_icon(Color.WHITE, false, Color("faf9f4")))
		check.size_flags_vertical = SIZE_SHRINK_END
		check.custom_minimum_size.y = 28
		check.set_pressed_no_signal(bool(_selected[key]))
		check.pressed.connect(_edit_checkbox.bind(check, key))
		fields.add_child(check)
		return
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 3)
	fields.add_child(stack)
	_caption(stack, field[0]).custom_minimum_size.y = 17
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	stack.add_child(row)
	if field[1] is Array:
		var option := _picker(row, 66)
		option.custom_minimum_size.y = 29
		option.fit_to_longest_item = true
		option.add_theme_font_size_override("font_size", 13)
		var choices: Array = field[1]
		for item: String in choices:
			option.add_item(item)
		option.select(choices.find(_selected[key]))
		option.item_selected.connect(_edit_option.bind(key, choices))
		return
	var input := LineEdit.new()
	input.name = "EventField_" + key
	input.custom_minimum_size = Vector2(70, 29)
	input.add_theme_font_size_override("font_size", 13)
	input.expand_to_text_length = false
	input.select_all_on_focus = true
	input.text = _number_text(_selected[key])
	# 绑定事件对象，切换角色或标记时失焦的旧输入不会写到新的事件上。
	input.text_submitted.connect(_edit_text.bind(key, input, _selected))
	input.focus_exited.connect(_edit_on_blur.bind(key, input, _selected))
	row.add_child(input)
	_caption(row, field[5])


## 保留原稿的正整数字样，同时保留缩放、播放速率的小数。
func _number_text(value: float) -> String:
	return str(roundi(value)) if is_equal_approx(value, roundf(value)) else str(snappedf(value, 0.01))


## 数字框失焦时按回车的规则提交。
func _edit_on_blur(key: String, input: LineEdit, event: Dictionary) -> void:
	_edit_text(input.text, key, input, event)


## 有效数字按字段范围写入，冲突或输入无效时复原原读数。
func _edit_text(text: String, key: String, input: LineEdit, event: Dictionary) -> void:
	if not is_same(_selected, event):
		return
	var trimmed := text.strip_edges()
	if trimmed.is_valid_float() and is_finite(float(trimmed)):
		_edit_number(float(trimmed), key)
	input.text = _number_text(event[key])


## 直接编辑时间时随之寻帧。同轨已有事件时保留原位置。
func _edit_number(value: float, key: String) -> void:
	if _selected.is_empty():
		return
	var effect := String(_selected["type"])
	if key == "at":
		if not _move_event(roundi(value)):
			return
		_scrub_to(int(_selected["at"]))
	else:
		_selected[key] = _valid_value(EFFECTS[effect][key], value)
	_store_timeline()
	_refresh_track_geometry()


## 勾选项受既有长按屏蔽控制，避免拖动工具时误写参数。
func _edit_checkbox(check: CheckBox, key: String) -> void:
	if not _ignore_button:
		_selected[key] = check.button_pressed
		_store_timeline()
	check.set_pressed_no_signal(bool(_selected[key]))


## 选择素材或挂点保证取值来自当前配置表内的选项。
func _edit_option(index: int, key: String, choices: Array) -> void:
	if index >= 0 and index < choices.size():
		_selected[key] = choices[index]
		_store_timeline()


## 轻重预设和恢复只改选中事件自身，不移动时间或改变同轨其他事件。
func _apply_preset(factor: float) -> void:
	var type := String(_selected["type"])
	for key: String in EFFECTS[type]:
		var field: Array = EFFECTS[type][key]
		if factor == 1.0:
			_selected[key] = _default_value(field)
		elif field.size() > 2:
			_selected[key] = _valid_value(field, float(field[1]) * factor)
	_store_timeline()
	_rebuild_editor()
	_refresh_track_geometry()


## 单项试听在当前游标单独触发，不消费时间轴后续事件。
func _preview_event() -> void:
	_pause_motion()
	_trigger_event(_selected, false)


## 删除所选事件时保留局部时间，重新确定后续事件起点。
func _remove_selected() -> void:
	_pause_motion()
	_events.erase(_selected)
	_selected = {}
	_seek_to(roundi(_time_ms))
	_store_timeline()
	_rebuild_markers()
	_rebuild_editor()


## 旧版按角色、动作、命中档分组，新版在同一文件下使用独立时间轴小节。
func _section() -> String:
	return "%s/%s/%s" % [_role.uri_encode(), _action.uri_encode(), _case]


## 旧配置只在首次打开该档时迁移，保留五种原效果及设置。
func _load_timeline() -> void:
	_events.clear()
	_enabled.clear()
	_selected = {}
	if _duration <= 0:
		return
	var section := _section() + "/timeline"
	var saved: Variant = _config.get_value(section, "events", [])
	var tracks: Variant = _config.get_value(section, "enabled", {})
	for type: String in EFFECTS:
		_enabled[type] = bool(tracks.get(type, true)) if tracks is Dictionary else true
	if _config.has_section_key(section, "events"):
		if saved is Array:
			for item in saved:
				if item is not Dictionary or not EFFECTS.has(item.get("type", "")):
					continue
				var saved_at: Variant = item.get("at", 0)
				var at := int(saved_at) if (saved_at is int or saved_at is float) and is_finite(float(saved_at)) else 0
				var copy := _new_event(String(item["type"]), at)
				for key: String in EFFECTS[copy["type"]]:
					copy[key] = _valid_value(EFFECTS[copy["type"]][key], item.get(key, copy[key]))
				_events.append(copy)
	elif _role == "warrior" and _action == "attack" and _case == 0 and not _has_legacy_settings():
		_seed_design_timeline()
	elif _action == String(_spine.get("attack_animation", "attack")) or _action == "cast":
		# 旧工具的合成命中使用源动作 42% 处，调过的值迁移到同一时刻。
		var at := roundi(_duration * 0.42)
		for type: String in EFFECTS:
			if type == "特效":
				continue
			var old_type := "命中音" if type == "音效" else type
			var old_section := _section() + "/" + old_type.uri_encode()
			var event := _new_event(type, at)
			for key: String in EFFECTS[type]:
				event[key] = _valid_value(EFFECTS[type][key], _config.get_value(old_section, key, event[key]))
			_enabled[type] = bool(_config.get_value(old_section, "enabled", true))
			_events.append(event)
	_events.sort_custom(_event_before)
	for event in _events:
		if event["type"] == "顿帧":
			_selected = event
			break
	if _selected.is_empty() and not _events.is_empty():
		_selected = _events[0]


## 有旧参数时按原档迁移，不把设计示例覆盖到用户的本机参数。
func _has_legacy_settings() -> bool:
	for type: String in ["顿帧", "震屏", "闪白", "击退", "命中音"]:
		if _config.has_section(_section() + "/" + type.uri_encode()):
			return true
	return false


## 默认的战士普攻示例按批准图在 720 毫秒对齐四条命中反馈。
func _seed_design_timeline() -> void:
	for type: String in EFFECTS:
		_events.append(_new_event(type, 790 if type == "击退" else 720))
	var shake := _events[1]
	shake["px"] = 6.0
	var swing := _new_event("特效", 440)
	swing.merge({"cue": "出手", "asset": "挥砍弧光", "anchor": "攻击方身体"}, true)
	_events.append(swing)
	var sound := _new_event("音效", 400)
	sound.merge({"cue": "出手", "asset": "挥击", "volume": 55.0}, true)
	_events.append(sound)


## 新增事件携带显式默认参数，用户自己的旧配置只在迁移时应用。
func _new_event(type: String, at: int) -> Dictionary:
	var event := {"type": type, "at": clampi(at, 0, _duration)}
	for key: String in EFFECTS[type]:
		event[key] = _default_value(EFFECTS[type][key])
	return event


## 复选、下拉和数值来自同一份字段表，选项默认第一个。
func _default_value(field: Array) -> Variant:
	return field[1][0] if field[1] is Array else field[1]


## 从磁盘或控件读取的数据都经过原字段约束，再加入事件队列。
func _valid_value(field: Array, value: Variant) -> Variant:
	var fallback: Variant = _default_value(field)
	if field[1] is Array:
		return value if value in field[1] else fallback
	if fallback is bool:
		return value if value is bool else fallback
	if (value is float or value is int) and is_finite(float(value)):
		return clampf(snappedf(float(value), field[4]), field[2], field[3])
	return fallback


## 同时刻按轨道顺序触发，让顿帧先于其他轨道登记。
func _event_before(a: Dictionary, b: Dictionary) -> bool:
	if a["at"] != b["at"]:
		return a["at"] < b["at"]
	return EFFECTS.keys().find(a["type"]) < EFFECTS.keys().find(b["type"])


## 编排变化即时更新内存，并合并连续输入的磁盘写入。
func _store_timeline() -> void:
	if _duration <= 0:
		return
	var section := _section() + "/timeline"
	_config.set_value(section, "events", _events.duplicate(true))
	_config.set_value(section, "enabled", _enabled.duplicate())
	_save_after = 0.25


## 先写同目录临时文件再替换，写失败时保留已有配置。
func _save() -> void:
	_save_after = 0.0
	var temp := SAVE_PATH + ".tmp"
	var error := _config.save(temp)
	if error == OK:
		error = DirAccess.rename_absolute(temp, SAVE_PATH)
	if error != OK:
		push_warning("打击感调试配置保存失败：%s" % error_string(error))
