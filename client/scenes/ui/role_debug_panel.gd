extends CanvasLayer
## 两个场景共用调参控件。面板只显示并提交值，目标与覆盖由各自场景持有。

signal value_changed(target_id: String, key: String, value: float)
signal restore_requested(target_id: String)
signal writeback_requested(target_id: String)
signal input_boundary_changed

const HitFeelPanel := preload("res://scenes/ui/hit_feel_debug_panel.gd")
const CjkFont := preload("res://scenes/ui/cjk_font.gd")
const FIELDS := {
	"speed": ["移速（单位/秒）", 10.0, 600.0, 1.0, "%.0f"],
	"run_speed": ["移动动作倍率", 0.10, 10.00, 0.01, "%.2f"],
	"scale": ["Spine 缩放倍率", 0.25, 10.00, 0.01, "%.2f"],
}

var hit_feel: HitFeelPanel
var _target_id := ""
var _button: Button
var _panel: PanelContainer
var _target_label: Label
var _restore: Button
var _writeback: Button
var _status: Label
var _sliders: Dictionary[String, HSlider] = {}
var _fields: Dictionary[String, LineEdit] = {}


## 入口常驻，面板收起时仅入口接收鼠标；全屏根节点不拦截场景输入。
func _ready() -> void:
	layer = 20
	var root := Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var theme := Theme.new()
	theme.default_font = CjkFont.get_font()
	theme.default_font_size = 20
	# 低值也能看见完整轨道，避免把滑条剩余部分误认为不可拖动区域。
	var rail := StyleBoxFlat.new()
	rail.bg_color = Color("605147")
	rail.set_corner_radius_all(3)
	rail.set_content_margin_all(4)
	theme.set_stylebox("slider", "HSlider", rail)
	var filled := rail.duplicate() as StyleBoxFlat
	filled.bg_color = Color("c4a07e")
	theme.set_stylebox("grabber_area", "HSlider", filled)
	theme.set_stylebox("grabber_area_highlight", "HSlider", filled)
	root.theme = theme
	add_child(root)

	_button = Button.new()
	_button.name = "Toggle"
	_button.text = "调试工具"
	_button.focus_mode = Control.FOCUS_NONE
	_button.mouse_force_pass_scroll_events = false
	root.add_child(_button)
	_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_button.offset_left = -164
	_button.offset_right = -16
	_button.offset_top = 12
	_button.offset_bottom = 56
	_button.pressed.connect(_toggle)

	_panel = PanelContainer.new()
	_panel.name = "Options"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.mouse_force_pass_scroll_events = false
	_panel.hide()
	var style := StyleBoxFlat.new()
	style.bg_color = Color("211a17")
	style.border_color = Color("8e745c")
	style.set_border_width_all(2)
	style.set_corner_radius_all(7)
	style.set_content_margin_all(16)
	_panel.add_theme_stylebox_override("panel", style)
	root.add_child(_panel)
	_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_panel.offset_left = -504
	_panel.offset_right = -16
	_panel.offset_top = 64

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 9)
	_panel.add_child(column)
	_target_label = Label.new()
	_target_label.name = "Target"
	column.add_child(_target_label)
	for key: String in FIELDS:
		_add_row(column, key)
	_restore = Button.new()
	_restore.name = "Restore"
	_restore.text = "恢复默认"
	_restore.focus_mode = Control.FOCUS_NONE
	_restore.size_flags_horizontal = Control.SIZE_SHRINK_END
	_restore.custom_minimum_size = Vector2(116, 40)
	_restore.pressed.connect(_request_restore)
	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.add_theme_constant_override("separation", 10)
	column.add_child(actions)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	actions.add_child(spacer)
	actions.add_child(_restore)
	_writeback = Button.new()
	_writeback.name = "Writeback"
	_writeback.text = "回填到数据表"
	_writeback.focus_mode = Control.FOCUS_NONE
	_writeback.custom_minimum_size = Vector2(150, 40)
	_writeback.pressed.connect(_request_writeback)
	actions.add_child(_writeback)
	# 结果行常驻，写入本机失败与回填失败都在这里如实显示。
	_status = Label.new()
	_status.name = "Status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = 452
	_status.add_theme_font_size_override("font_size", 16)
	column.add_child(_status)
	show_target("", "", {}, true)


## 复用场景已载入的角色表、调试主题和输入边界。
func enable_hit_feel(roles: Dictionary) -> void:
	if hit_feel != null:
		return
	var column := _target_label.get_parent()
	var entry := Button.new()
	entry.name = "HitFeelEntry"
	entry.text = "打击感调试"
	entry.focus_mode = Control.FOCUS_NONE
	entry.custom_minimum_size.y = 40
	column.add_child(entry)
	column.move_child(entry, 0)
	hit_feel = HitFeelPanel.new()
	hit_feel.name = "HitFeelDebug"
	_panel.get_parent().add_child(hit_feel)
	hit_feel.configure_roles(roles)
	entry.pressed.connect(_open_hit_feel)


## 选择后收起右上角工具列表，让新开关独立管理浮窗。
func _open_hit_feel() -> void:
	_panel.hide()
	hit_feel.open_panel()
	input_boundary_changed.emit()


## 滑条按表内范围拖动；数字框可提交超出滑条范围的有限数值，只有数字框获得键盘焦点。
func _add_row(column: VBoxContainer, key: String) -> void:
	var spec: Array = FIELDS[key]
	var row := HBoxContainer.new()
	row.name = key
	row.add_theme_constant_override("separation", 12)
	column.add_child(row)
	var title := Label.new()
	title.text = spec[0]
	title.custom_minimum_size.x = 156
	row.add_child(title)

	var slider := HSlider.new()
	slider.name = "Slider"
	slider.focus_mode = Control.FOCUS_NONE
	slider.scrollable = false
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.min_value = spec[1]
	slider.max_value = spec[2]
	slider.step = spec[3]
	slider.allow_lesser = true
	slider.allow_greater = true
	_sliders[key] = slider
	slider.value_changed.connect(_on_slider_changed.bind(key))
	row.add_child(slider)

	var field := LineEdit.new()
	field.name = "Value"
	field.custom_minimum_size = Vector2(92, 38)
	field.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	field.context_menu_enabled = false
	field.select_all_on_focus = true
	_fields[key] = field
	field.focus_entered.connect(_on_focus_entered)
	field.focus_exited.connect(_on_focus_exited.bind(key))
	field.text_submitted.connect(_on_text_submitted.bind(key))
	row.add_child(field)


## 目标变化时丢弃旧草稿，恢复后可强制重显。正常逐帧刷新保留当前编辑内容。
func show_target(target_id: String, caption: String, values: Dictionary, force: bool = false) -> void:
	if target_id == _target_id and not force:
		return
	_cancel_draft()
	_target_id = target_id
	var available := not target_id.is_empty()
	_target_label.text = caption if available else "当前无可调角色"
	_restore.disabled = not available
	_writeback.disabled = not available
	show_status("改动会按职业保存在本机，点「回填到数据表」才写入表格" if available else "", "info")
	for key: String in FIELDS:
		var slider := _sliders[key]
		slider.editable = available
		_fields[key].editable = available
		_fields[key].focus_mode = Control.FOCUS_CLICK if available else Control.FOCUS_NONE
		slider.set_value_no_signal(float(values.get(key, slider.min_value)))
		_render_value(key)


## 调试工具的数字框获得焦点时，场景让出键盘和持续方向输入。
func owns_keyboard() -> bool:
	return _owns_role_field() or (hit_feel != null and hit_feel.owns_keyboard())


## 原角色输入框有独立的草稿和回填规则。
func _owns_role_field() -> bool:
	return _panel != null and _panel.visible and _fields.values().has(get_viewport().gui_get_focus_owner())


## 位置使用视口坐标，同时包含角色调参窗口和打击感工具。
func covers_point(pos: Vector2) -> bool:
	return _button != null and visible and (
		_button.get_global_rect().has_point(pos) or (_panel.visible and _panel.get_global_rect().has_point(pos))
		or (hit_feel != null and hit_feel.covers_point(pos))
	)


## 先交给打击感面板处理长按手势，再处理数值框的撤销和失焦提交。
func capture_before_gui(event: InputEvent) -> bool:
	if hit_feel != null and hit_feel.capture_before_gui(event):
		return true
	if not _owns_role_field():
		return false
	if event.is_action_pressed("cancel_layer"):
		_cancel_draft()
		return true
	if event is InputEventMouseButton and event.pressed and not covers_point(event.position):
		get_viewport().gui_get_focus_owner().release_focus()
		return true
	return false


## GUI 没有认领的调参键鼠事件也不落入走位、选人或技能的场景入口。
func blocks_game_input(event: InputEvent) -> bool:
	if event is InputEventMouse or event is InputEventScreenTouch:
		return covers_point(event.position)
	return owns_keyboard() and (event is InputEventKey or event is InputEventAction or event is InputEventJoypadButton)


## 面板切换时结束当前输入捕获；已应用的参数仍在场景中。
func _toggle() -> void:
	_panel.visible = not _panel.visible
	input_boundary_changed.emit()


## 请求场景按当前目标读取表内默认值，面板不保留一份可写配置。
func _request_restore() -> void:
	if not _target_id.is_empty():
		restore_requested.emit(_target_id)


## 回填前先提交仍在编辑的数字框：用户点一次就要按刚输入的值写表。
func _request_writeback() -> void:
	_flush_edit()
	if not _target_id.is_empty():
		writeback_requested.emit(_target_id)


## 场景把本机保存或回填的结果交回面板，ok/error/info 只影响文字颜色。
func show_status(text: String, tone: String = "info") -> void:
	if _status == null:
		return
	_status.text = text
	var color := Color("b9a795")
	if tone == "ok":
		color = Color("a7d18b")
	elif tone == "error":
		color = Color("e8a08a")
	_status.add_theme_color_override("font_color", color)


## 把焦点里的草稿按正常提交规则确认，非法输入回退到已应用值。
func _flush_edit() -> void:
	for key: String in _fields:
		if _fields[key].has_focus():
			_commit(key)
			_fields[key].release_focus()
			return


## 滑条拖动即时应用，显示以滑条规整后的值为准。
func _on_slider_changed(value: float, key: String) -> void:
	_render_value(key)
	if not _target_id.is_empty():
		value_changed.emit(_target_id, key, value)


## 进入数字编辑时清理游戏输入，避免把编辑键同时用于走位。
func _on_focus_entered() -> void:
	input_boundary_changed.emit()


## 失焦提交有效草稿，并要求游戏等方向键和摇杆回中再继续。
func _on_focus_exited(key: String) -> void:
	_commit(key)
	input_boundary_changed.emit()


## 回车与失焦走同一提交入口；数值不变时不重发信号。
func _on_text_submitted(_text: String, key: String) -> void:
	_commit(key)
	_fields[key].release_focus()


## 有限数字才进入业务层，只按步长规整，不再按滑条边界截断。
func _commit(key: String) -> void:
	var text := _fields[key].text.strip_edges()
	var slider := _sliders[key]
	if not _target_id.is_empty() and text.is_valid_float():
		var value := text.to_float()
		if is_finite(value):
			slider.value = snappedf(value, slider.step)
	_render_value(key)


## 把当前已应用值写回数字框；没有目标时显示空占位。
func _render_value(key: String) -> void:
	var format: String = FIELDS[key][4]
	_fields[key].text = "—" if _target_id.is_empty() else format % _sliders[key].value


## 先恢复值再释放旧焦点，避免失焦提交已作废的文本。
func _cancel_draft() -> void:
	for key: String in _fields:
		if _fields[key].has_focus():
			_render_value(key)
			_fields[key].release_focus()
			return
