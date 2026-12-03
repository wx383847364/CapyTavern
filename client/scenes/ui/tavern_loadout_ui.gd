extends Control
## 酒馆整备的双窗与一次换装比较。节点按需建立，背包格与窗口在会话内复用。

const TavernRoster := preload("res://scripts/tavern/tavern_roster.gd")
const BattleConfig := preload("res://scripts/battle/battle_config.gd")
const BAG_COLUMNS := 6
const BAG_CELL_SIZE := 54
const BAG_CELL_PITCH := 62
const PAGE_SIZE := 36
const ROLE_SIZE := Vector2(695, 676)
const BAG_SIZE := Vector2(454, 550)
const COMPARE_SIZE := Vector2(432, 308)
const COMPARE_MARGIN := 24.0
const ITEM_TIP_MARGIN := 12
const ITEM_TIP_GAP := 12
const ITEM_TIP_WIDTH := 240
const ITEM_TIP_LAYER := 30
const LEFT_SLOTS := ["helmet", "chest", "weapon", "legs"]
const RIGHT_SLOTS := ["shoulder", "boots", "ring", "amulet"]
const DIM := Color("c9b8a2")
const GOLD := Color("f2d299")
const GOOD := Color("9adb9e")
const ATLAS_REGIONS := {
	"window": Rect2(4, 4, 64, 64), "section": Rect2(100, 4, 64, 64), "tooltip": Rect2(196, 4, 64, 64),
	"button": Rect2(292, 4, 64, 40), "selected": Rect2(4, 100, 64, 40), "close": Rect2(100, 100, 36, 36),
	"empty": Rect2(196, 100, 72, 71), "selected_slot": Rect2(292, 100, 72, 72),
	"weapon": Rect2(4, 196, 48, 48), "helmet": Rect2(100, 196, 48, 48), "chest": Rect2(196, 196, 48, 48), "shoulder": Rect2(292, 196, 48, 48),
	"legs": Rect2(4, 292, 48, 48), "boots": Rect2(100, 292, 48, 48), "ring": Rect2(196, 292, 48, 48), "amulet": Rect2(292, 292, 48, 48),
}
const PORTRAIT_REGIONS := {"rogue": Rect2(2, 402, 48, 48), "warrior": Rect2(102, 402, 48, 48), "mage": Rect2(202, 402, 48, 48), "priest": Rect2(302, 402, 48, 48)}

signal closed_all
signal route_requested(kind: String)
signal notice(text: String)
signal comparison_changed
signal equip_requested(comparison: Dictionary)

var roster: TavernRoster
var run_action: Callable
var skill_text: Callable
var _windows: Array[String] = []
var _target := ""
var _from_sortie := false
var _slot := ""
var _comparison: Dictionary = {}
var _drag_revision := 0
var _request_origin := Vector2.ZERO
var _atlas: Dictionary = {}
var _styles: Dictionary = {}
var _portraits: Dictionary = {}
var _role: Panel
var _role_content: Control
var _team: Control
var _role_options: Control
var _role_slots: Dictionary = {}
var _portrait: TextureRect
var _portrait_name: Label
var _candidate_box: HBoxContainer
var _role_footer: Button
var _empty_role: Button
var _team_key: Array = []
var _role_key: Array = []
var _bag: Panel
var _cells: Array[Button] = []
var _bag_rows: Array[Dictionary] = []
var _bag_needs_data := true
var _bag_key: Array = []
var _filters: Array[Button] = []
var _filter := 0
var _page := 0
var _sorted := false
var _counter: Label
var _page_label: Label
var _empty_filter: Label
var _previous: Button
var _next: Button
var _compare: Panel
var _compare_scroll: ScrollContainer
var _compare_title: Label
var _compare_items: Label
var _compare_text: Label
var _item_tip: PanelContainer
var _item_tip_title: Label
var _item_tip_details: Label
var _item_tip_source: Button


## 沿用酒馆字体与图集，整备窗口共用一个即时装备提示框。
func setup(value: TavernRoster, shared_theme: Theme, action: Callable, formal_text: Callable) -> void:
	roster = value
	theme = shared_theme
	run_action = action
	skill_text = formal_text
	name = "loadout"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(_layout)
	var source := load("res://assets/ui/prepare/prepare_atlas.png") as Texture2D
	for key: String in ATLAS_REGIONS:
		_atlas[key] = _slice(source, ATLAS_REGIONS[key])
	for key: String in ["window", "section", "tooltip", "button", "selected"]:
		var style := StyleBoxTexture.new()
		style.texture = _atlas[key]
		for side: Side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			style.set_texture_margin(side, 14)
			style.set_content_margin(side, 4)
		_styles[key] = style
	for key: String in ["empty", "selected_slot"]:
		var style := StyleBoxTexture.new()
		style.texture = _atlas[key]
		style.set_content_margin_all(2)
		_styles[key] = style
	# 底部详情只在有溢出时出现滚动条，深色轨道和亮色滑块便于识别。
	for key: String in ["scroll_track", "scroll_grabber"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("503321") if key == "scroll_track" else Color("b38954")
		style.set_content_margin_all(4)
		style.set_corner_radius_all(4)
		_styles[key] = style
	_build_item_tip()


## 图集切片复用原纹理，并裁掉线性采样可能读到的相邻区域。
func _slice(source: Texture2D, region: Rect2) -> AtlasTexture:
	var result := AtlasTexture.new()
	result.atlas = source
	result.region = region
	result.filter_clip = true
	return result


## 显示进入整备时请求的子窗；场景货台默认开角色。
func enter(window: String, target: String, from_sortie: bool) -> void:
	show()
	_from_sortie = from_sortie
	if not target.is_empty() and roster.service.is_recruited(target):
		_target = target
	elif _target.is_empty() or not roster.service.is_recruited(_target):
		_target = roster.inspected_class()
	open_window(window if not window.is_empty() else "role", target)


## 离开顶层整备时清理预览与拖拽，保留已创建节点及会话筛选状态。
func leave() -> void:
	_cancel_drag()
	_clear_comparison()
	_drag_revision += 1
	_windows.clear()
	_reset_slot()
	_layout()
	hide()


## 常驻入口可独立开关窗口；队伍头像请求只打开和切换查看对象。
func open_window(window: String, target: String = "", toggle: bool = false) -> void:
	if toggle and _windows.has(window):
		_close_window(window)
		return
	if not target.is_empty() and target != _target and roster.service.is_recruited(target):
		_pick_member(target)
	if window == "role" and _role == null:
		_build_role()
	elif window == "bag" and _bag == null:
		_build_bag()
	_windows.erase(window)
	_windows.append(window)
	_layout()
	refresh(false)


## 顶层门禁只在最后一窗关闭时退出；来自出征时回原出征摘要。
func _close_window(window: String) -> void:
	_cancel_drag()
	_clear_comparison()
	_drag_revision += 1
	_windows.erase(window)
	if window == "role":
		_reset_slot()
	if _windows.is_empty():
		if _from_sortie:
			route_requested.emit("sortie")
		else:
			closed_all.emit()
	else:
		_layout()


## 清理已选槽和描边，重新打开角色窗时直接复用默认候选区。
func _reset_slot() -> void:
	if not _slot.is_empty():
		_slot = ""
		if _role != null:
			_refresh_candidates()


## Esc 依次处理引擎拖拽、比较、最上层子窗。
func escape() -> bool:
	if _cancel_drag():
		return true
	if not _comparison.is_empty():
		_clear_comparison()
		return true
	if not _windows.is_empty():
		_close_window(_windows.back())
		return true
	return false


## 取消 GUI 拖拽并使旧负载失效，按钮与场景输入共用这层门禁。
func _cancel_drag() -> bool:
	if not get_viewport().gui_is_dragging():
		return false
	_drag_revision += 1
	get_viewport().gui_cancel_drag()
	return true


## 持有、穿戴或出征配置变化后刷新背包；套装提示会随阵容和专精更新。
func refresh(data_changed: bool) -> void:
	if data_changed:
		var state := roster.service.state
		var key: Array = [state["ownedItems"], state["equips"], state["slots"], roster.service.mage_spec()]
		if _bag_key != key:
			_bag_key = key.duplicate(true)
			_bag_needs_data = true
	if _windows.has("role"):
		_refresh_role()
	if _windows.has("bag"):
		if _bag_needs_data:
			_refresh_bag()
		else:
			_focus_bag()


## 根据逻辑视口摆放双窗和当前提示；比较优先放在窗外，空间不足时叠在当前窗上。
func _layout() -> void:
	var area := size
	var paired := _windows.size() == 2
	if _role != null:
		_role.visible = _windows.has("role")
		_role.position = Vector2((area.x - (ROLE_SIZE.x + 15 + BAG_SIZE.x if paired else ROLE_SIZE.x)) * 0.5, (area.y - ROLE_SIZE.y) * 0.5)
	if _bag != null:
		_bag.visible = _windows.has("bag")
		_bag.position = Vector2(_role.position.x + ROLE_SIZE.x + 15 if paired else (area.x - BAG_SIZE.x) * 0.5, (area.y - BAG_SIZE.y) * 0.5)
	_position_item_tip()
	if _compare == null or not _compare.visible:
		return
	var anchor := _bag if _windows.has("bag") else _role
	var limit := Vector2.ONE * COMPARE_MARGIN
	_compare.size = COMPARE_SIZE.min((area - 2.0 * limit).max(Vector2.ZERO))
	var last_position := (area - _compare.size - limit).max(limit)
	var px := anchor.position.x + anchor.size.x + 12
	if px > last_position.x:
		var left_edge := _role.position.x if paired else anchor.position.x
		px = left_edge - _compare.size.x - 12
		if px < COMPARE_MARGIN:
			px = anchor.position.x + (anchor.size.x - _compare.size.x) * 0.5
	_compare.position = Vector2(px, _request_origin.y - 25).clamp(limit, last_position)


## 放置逻辑像素控件，布局顺序与数据槽位顺序解耦。
func _place(parent: Node, node: Control, rect: Rect2, node_name: String = "") -> void:
	if not node_name.is_empty():
		node.name = node_name
	node.position = rect.position
	node.size = rect.size
	parent.add_child(node)


## 使用共享九宫格绘制窗框、区块和比较框。
func _panel(parent: Node, rect: Rect2, style: String, node_name: String = "") -> Panel:
	var panel := Panel.new()
	panel.add_theme_stylebox_override("panel", _styles[style])
	_place(parent, panel, rect, node_name)
	return panel


## 文字标签默认不抢鼠标，装备格和窗口接管交互。
func _label(parent: Node, rect: Rect2, value: String, font_size: int = 18, color: Color = DIM, node_name: String = "") -> Label:
	var label := Label.new()
	label.text = value
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	_place(parent, label, rect, node_name)
	return label


## 装备图标按钮用指针进出信号驱动提示，节点隐藏或移除时同步收起。
func _button(parent: Node, rect: Rect2, value: String, action: Callable, node_name: String, cell: bool = false) -> Button:
	var button := Button.new()
	button.text = value
	button.focus_mode = Control.FOCUS_NONE
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.add_theme_font_size_override("font_size", 16)
	button.add_theme_stylebox_override("normal", _styles["empty" if cell else "button"])
	button.add_theme_stylebox_override("hover", _styles["selected_slot" if cell else "selected"])
	button.add_theme_stylebox_override("pressed", _styles["selected_slot" if cell else "selected"])
	button.add_theme_stylebox_override("disabled", _styles["empty" if cell else "button"])
	button.pressed.connect(action)
	if cell:
		button.mouse_entered.connect(_show_item_tip.bind(button))
		button.mouse_exited.connect(_hide_item_tip.bind(button))
		button.visibility_changed.connect(_hide_item_tip.bind(button))
		button.tree_exiting.connect(_hide_item_tip.bind(button))
	_place(parent, button, rect, node_name)
	return button


## 提示使用高于酒馆界面的画布层，重叠时只覆盖画面，整棵控件树透传鼠标。
func _build_item_tip() -> void:
	var layer := CanvasLayer.new()
	layer.layer = ITEM_TIP_LAYER
	add_child(layer)
	_item_tip = PanelContainer.new()
	_item_tip.theme = theme
	var style := _styles["tooltip"].duplicate() as StyleBoxTexture
	style.set_content_margin_all(14)
	_item_tip.add_theme_stylebox_override("panel", style)
	_item_tip.custom_minimum_size.x = ITEM_TIP_WIDTH
	_item_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_item_tip.hide()
	_place(layer, _item_tip, Rect2(0, 0, ITEM_TIP_WIDTH, 0), "equipment_tip")
	_item_tip.resized.connect(_position_item_tip)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 5)
	_item_tip.add_child(column)
	# 装备文案已按属性分行，保留原行，首帧按文字实际尺寸铺开。
	_item_tip_title = _label(column, Rect2(), "", 22, GOLD, "equipment_tip_title")
	_item_tip_details = _label(column, Rect2(), "", 18, DIM, "equipment_tip_details")


## 与当前图标上缘对齐，优先放右侧，靠近屏幕边缘时翻到左侧并收进视口。
func _position_item_tip() -> void:
	if _item_tip_source == null:
		return
	var slot_rect := _item_tip_source.get_global_rect()
	var margin := Vector2.ONE * ITEM_TIP_MARGIN
	var limit := (get_viewport_rect().size - _item_tip.size - margin).max(margin)
	var x := slot_rect.end.x + ITEM_TIP_GAP
	if x > limit.x:
		x = slot_rect.position.x - _item_tip.size.x - ITEM_TIP_GAP
	_item_tip.position = Vector2(x, slot_rect.position.y).clamp(margin, limit)


## 复用格子换绑物品时，指针仍在格子上就地更新提示，包括换装或筛选造成的空格。
func _set_item_tip(button: Button, text: String) -> void:
	button.set_meta(&"item_tip", text)
	if get_viewport().gui_get_hovered_control() == button:
		_show_item_tip(button)


## 指针进入时立即显示当前物品，无需等待停留时间。
func _show_item_tip(button: Button) -> void:
	var text := String(button.get_meta(&"item_tip", ""))
	if text.is_empty():
		_hide_item_tip(button)
		return
	var parts := text.split("\n", true, 1)
	_item_tip_source = button
	_item_tip_title.text = parts[0]
	_item_tip_details.text = parts[1]
	_item_tip.reset_size()
	_position_item_tip()
	_item_tip.show()


## 只收起当前来源的提示，避免上一格的退出事件清掉下一格的内容。
func _hide_item_tip(button: Button) -> void:
	if _item_tip_source == button:
		_item_tip_source = null
		_item_tip.hide()


## 两窗标题与关闭键复用同一切片，关闭键保留明确的辅助提示。
func _header(panel: Panel, title: String, window: String, width: float) -> void:
	_label(panel, Rect2(24, 13, width - 100, 40), title, 29, GOLD)
	var close := _button(panel, Rect2(width - 54, 14, 36, 36), "", _close_window.bind(window), window + "_close")
	close.icon = _atlas["close"]
	close.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	close.expand_icon = true
	close.tooltip_text = "关闭" + title


## 角色窗固定搭建队伍区、装备八槽和详情位，装备名称交给悬停提示。
func _build_role() -> void:
	_role = _panel(self, Rect2(Vector2.ZERO, ROLE_SIZE), "window", "character_window")
	_header(_role, "角色", "role", ROLE_SIZE.x)
	_empty_role = _button(_role, Rect2(207, 300, 280, 52), "还没有队员　去招募", _route.bind("recruit"), "prepare_to_recruit")
	_role_content = Control.new()
	_role_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(_role, _role_content, Rect2(Vector2.ZERO, ROLE_SIZE))
	_team = _panel(_role_content, Rect2(16, 63, 663, 76), "section")
	var equipment := _panel(_role_content, Rect2(16, 148, 663, 300), "section")
	var hud := load("res://assets/ui/battle/hud_atlas.png") as Texture2D
	for key: String in PORTRAIT_REGIONS:
		_portraits[key] = _slice(hud, PORTRAIT_REGIONS[key])
	_portraits["ranger_plate"] = load("res://assets/ui/prepare/ranger_portrait_plate.png")
	_portrait = TextureRect.new()
	_portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_place(equipment, _portrait, Rect2(230, 12, 204, 217))
	_portrait_name = _label(equipment, Rect2(181, 224, 302, 34), "", 22, GOLD)
	_portrait_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for slot_column: Array in [LEFT_SLOTS, RIGHT_SLOTS]:
		for i in slot_column.size():
			var slot_id := String(slot_column[i])
			var on_left := slot_column == LEFT_SLOTS
			var cell := _button(equipment, Rect2(17 if on_left else 582, 11 + 69 * i, 60, 60), "", _pick_slot.bind(slot_id), "equip_slot_" + slot_id, true)
			cell.icon = _atlas[slot_id]
			cell.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			cell.set_drag_forwarding(Callable(), _can_drop.bind(slot_id), _drop.bind(slot_id))
			var slot_label := _label(equipment, Rect2(86 if on_left else 438, 11 + 69 * i, 138, 60), roster.slot_name(slot_id), 17, DIM, "equip_label_" + slot_id)
			slot_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if on_left else HORIZONTAL_ALIGNMENT_RIGHT
			slot_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			_role_slots[slot_id] = cell
	_candidate_box = HBoxContainer.new()
	_candidate_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_candidate_box.add_theme_constant_override("separation", 6)
	_place(equipment, _candidate_box, Rect2(190, 258, 283, 36), "equipment_candidates")
	_role_options = _panel(_role_content, Rect2(16, 455, 663, 162), "section")
	_role_footer = _button(_role, Rect2(483, 625, 196, 36), "", _route.bind("sortie"), "prepare_to_sortie")


## 根据当前成员和穿戴快照更新装备提示；只切槽时仅重画候选区。
func _refresh_role() -> void:
	if _target.is_empty() or not roster.service.is_recruited(_target):
		_target = roster.inspected_class()
	var has_member := not _target.is_empty()
	_role_content.visible = has_member
	_role_footer.visible = has_member
	_empty_role.visible = not has_member
	if not has_member:
		return
	_role_footer.name = "prepare_back_sortie" if _from_sortie else "prepare_to_sortie"
	_role_footer.text = "返回出征" if _from_sortie else "去出征准备"
	var state := roster.service.state
	var team_key: Array = [_target, state["slots"], state["captainSlot"]]
	if _team_key != team_key:
		_team_key = team_key.duplicate(true)
		_build_team_buttons()
	var key: Array = [_target, state["slots"], state["captainSlot"], state["equips"].get(_target), roster.talent_of(_target), roster.service.mage_spec(), state["ownedItems"]]
	if _role_key == key:
		return
	_role_key = key.duplicate(true)
	# 现有职业头像是 48 像素的 HUD 切片，限制放大比例；盗贼使用独立立绘。
	var has_plate := _target == "rogue"
	_portrait.texture = _portraits["ranger_plate"] if has_plate else _portraits[_target]
	_portrait.position = Vector2(230, 12) if has_plate else Vector2(260, 49)
	_portrait.size = Vector2(204, 217) if has_plate else Vector2(144, 144)
	_portrait_name.text = "%s%s" % [roster.class_name_of(_target), "　★队长" if roster.captain_class() == _target else ""]
	var rows := roster.equip_view(_target)
	for row: Dictionary in rows:
		var slot_id := String(row["slot"])
		var button: Button = _role_slots[slot_id]
		_set_item_tip(button, roster.equipment_tooltip(row["current"], slot_id))
	_build_role_options()
	_refresh_candidates(rows)


## 常驻队伍顺序和队长标记来自存档，查看按钮不改动任何持久状态。
func _build_team_buttons() -> void:
	_clear(_team)
	for entry: Dictionary in roster.slots_view():
		var number := int(entry["number"])
		var class_id := String(entry["class_id"])
		var x := 8 + (number - 1) * 163
		if class_id.is_empty():
			_button(_team, Rect2(x, 9, 155, 56), "%d  空位 · 招募" % number, _route.bind("recruit"), "head_btn_%d" % number)
			continue
		var head := _button(_team, Rect2(x, 6, 155, 31), "%d  %s%s" % [number, entry["name"], " ★" if entry["captain"] else ""], _pick_member.bind(class_id), "head_btn_%d" % number)
		if class_id == _target:
			head.add_theme_stylebox_override("normal", _styles["selected"])
		var prev := _button(_team, Rect2(x, 39, 75, 29), "◀ 前移", _save_action.bind(roster.service.move_member.bind(class_id, -1), ""), "move_prev_%d" % number)
		var next := _button(_team, Rect2(x + 79, 39, 76, 29), "后移 ▶", _save_action.bind(roster.service.move_member.bind(class_id, 1), ""), "move_next_%d" % number)
		prev.disabled = number == 1
		next.disabled = number == 4


## 固定展示真实属性，技能和天赋明细放在两个可滚动区，常用动作保持可见。
func _build_role_options() -> void:
	_clear(_role_options)
	var view := roster.member_view(_target)
	var mage_spec := roster.service.mage_spec()
	var spec := roster.display_spec(_target, BattleConfig.formal_specs(roster.service.battle_slots(), mage_spec), roster.service.slot_of(_target), mage_spec)
	_label(_role_options, Rect2(9, 4, 640, 27), "生命 %d　护甲 %d　魔抗 %d　移速 %d　%s" % [view["max_hp"], view["armor"], view["magic_resist"], view["speed"], view["resource"]], 17)
	var status: Dictionary = view["set"]
	var set_text := "%s %d/%d" % [status["name"], status["have"], status["need"]]
	if bool(status["active"]) and spec != BattleConfig.MAGE_FROST:
		set_text += "（已生效）"
	_label(_role_options, Rect2(9, 32, 446, 25), "套装　%s" % set_text, 16, GOOD if bool(status["active"]) and spec != BattleConfig.MAGE_FROST else DIM, "set_status")
	var captain := _button(_role_options, Rect2(551, 5, 103, 27), "已是队长" if view["captain"] else "设为队长", _save_action.bind(roster.service.set_captain.bind(_target), "已设为队长"), "set_captain")
	captain.disabled = view["captain"]
	if _target == "mage":
		var frost := spec == BattleConfig.MAGE_FROST
		var fire_btn := _button(_role_options, Rect2(475, 32, 86, 27), "烈焰", _save_action.bind(roster.service.set_mage_spec.bind("mage.fire"), "法师已切换为烈焰"), "mage_spec_fire")
		var frost_btn := _button(_role_options, Rect2(568, 32, 86, 27), "寒霜", _save_action.bind(roster.service.set_mage_spec.bind(BattleConfig.MAGE_FROST), "法师已切换为寒霜"), "mage_spec_frost")
		fire_btn.disabled = not frost
		frost_btn.disabled = frost
	var skill_box := _scroll_column(_role_options, Rect2(9, 59, 319, 96), "role_skill_scroll")
	_detail(skill_box, String(view["attack"]))
	var effect := roster.set_effect(_target, spec)
	_detail(skill_box, effect, "formal_set_rule" if not spec.is_empty() else "")
	if spec.is_empty():
		for skill: Dictionary in view["skills"]:
			_detail(skill_box, "[%s] %s　%s" % [skill["key"], skill["name"], skill["text"]])
	else:
		_detail(skill_box, String(skill_text.call(spec, "\n")), "formal_skills")
	var talents := _scroll_column(_role_options, Rect2(339, 92, 315, 63), "role_talent_scroll")
	if not spec.is_empty():
		_detail(talents, "旧天赋保留选择，本批不生效", "formal_talent_rule")
	for option: Dictionary in roster.talent_options(_target):
		var id := String(option["id"])
		var caption := "天赋一" if id == "t1" else "天赋二"
		var talent := _button(_role_options, Rect2(339 if id == "t1" else 500, 60, 150, 28), caption + ("（当前）" if option["active"] else ""), _save_action.bind(roster.service.set_talent.bind(_target, id), "已选择" + caption), "talent_" + id)
		talent.disabled = option["active"]
		if spec.is_empty():
			_detail(talents, caption)
			var affected := ""
			for line: Dictionary in option["lines"]:
				_detail(talents, String(line["text"]))
				affected += String(line["text"])
			for skill: Dictionary in option["skills"]:
				if affected.contains(String(skill["name"])):
					_detail(talents, "→ %s　%s" % [skill["name"], skill["text"]])


## 共用纵向滚动布局。预留滚动条宽度，避免内容溢出时文字重新换行。
func _scroll_column(parent: Node, rect: Rect2, node_name: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	var bar := scroll.get_v_scroll_bar()
	bar.add_theme_stylebox_override("scroll", _styles["scroll_track"])
	bar.add_theme_stylebox_override("grabber", _styles["scroll_grabber"])
	bar.add_theme_stylebox_override("grabber_highlight", _styles["scroll_grabber"])
	bar.add_theme_stylebox_override("grabber_pressed", _styles["scroll_grabber"])
	_place(parent, scroll, rect, node_name)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 2)
	scroll.add_child(column)
	return column


## 明细支持换行，滚动容器接收滚轮和触摸。
func _detail(parent: VBoxContainer, value: String, node_name: String = "") -> void:
	var label := _label(parent, Rect2(), value, 16, DIM, node_name)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


## 切换查看对象时取消旧槽、旧比较和旧拖拽，查看操作不会写盘。
func _pick_member(class_id: String) -> void:
	if _target == class_id:
		return
	_cancel_drag()
	_clear_comparison()
	_drag_revision += 1
	_target = class_id
	_slot = ""
	if _windows.has("role"):
		_refresh_role()


## 查看一个真实槽位，旧比较失效；无替换也保留当前装备说明。
func _pick_slot(slot_id: String) -> void:
	_cancel_drag()
	_clear_comparison()
	_drag_revision += 1
	_slot = slot_id
	_refresh_candidates()


## 同槽候选用图标显示，悬停看物品详情，点选进入原有换装比较。
func _refresh_candidates(rows: Array = []) -> void:
	_clear(_candidate_box)
	for slot_id: String in _role_slots:
		var button: Button = _role_slots[slot_id]
		button.add_theme_stylebox_override("normal", _styles["selected_slot" if slot_id == _slot else "empty"])
	if _slot.is_empty():
		_candidate_note("选装备槽查看可替换装备")
		return
	if rows.is_empty():
		rows = roster.equip_view(_target)
	for row: Dictionary in rows:
		if row["slot"] != _slot:
			continue
		for candidate: Dictionary in row["candidates"]:
			var id := String(candidate["id"])
			var button := _button(_candidate_box, Rect2(), "", _candidate_clicked.bind(id), "candidate_" + id, true)
			button.custom_minimum_size = Vector2(36, 36)
			button.icon = _atlas[_slot]
			button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			button.add_theme_constant_override("icon_max_width", 28)
			_set_item_tip(button, roster.equipment_tooltip(id, _slot))
		if _candidate_box.get_child_count() == 0:
			_candidate_note("暂无其他可用装备", "no_candidates")
		return


## 候选区空态居中且不进入输入路径。
func _candidate_note(value: String, node_name: String = "") -> void:
	var label := _label(_candidate_box, Rect2(), value, 16, DIM, node_name)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


## 角色槽位内的点选与拖放共用同一比较入口。
func _candidate_clicked(id: String) -> void:
	_start_comparison(id, _slot, _role.position + Vector2(0, 210))


## 背包固定复用 36 个等大的方格，仅图标、提示和输入状态随物品变化。
func _build_bag() -> void:
	_bag = _panel(self, Rect2(Vector2.ZERO, BAG_SIZE), "window", "inventory_window")
	_header(_bag, "背包", "bag", BAG_SIZE.x)
	var names := ["全部", "装备", "消耗品", "材料"]
	for i in names.size():
		var filter := _button(_bag, Rect2(20 + i * 87, 65, 79, 36), names[i], _pick_filter.bind(i), "bag_filter_%d" % i)
		_filters.append(filter)
	_button(_bag, Rect2(368, 65, 66, 36), "整理", _sort_inventory, "bag_sort")
	for i in PAGE_SIZE:
		var at := Vector2(45 + (i % BAG_COLUMNS) * BAG_CELL_PITCH, 111 + floori(i / float(BAG_COLUMNS)) * BAG_CELL_PITCH)
		var cell := _button(_bag, Rect2(at, Vector2.ONE * BAG_CELL_SIZE), "", _inventory_clicked.bind(i), "bag_cell_%02d" % i, true)
		cell.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cell.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
		cell.add_theme_constant_override("icon_max_width", 38)
		cell.add_theme_stylebox_override("focus", _styles["selected_slot"])
		cell.set_drag_forwarding(_drag_data.bind(i), Callable(), Callable())
		_cells.append(cell)
	_empty_filter = _label(_bag, Rect2(20, 478, 414, 28), "", 17, DIM, "bag_empty")
	_empty_filter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_counter = _label(_bag, Rect2(20, 509, 134, 30), "", 18, GOLD, "bag_count")
	_previous = _button(_bag, Rect2(161, 507, 74, 34), "上一页", _change_page.bind(-1), "bag_previous")
	_page_label = _label(_bag, Rect2(242, 509, 107, 30), "", 17, DIM, "bag_page")
	_page_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_next = _button(_bag, Rect2(360, 507, 74, 34), "下一页", _change_page.bind(1), "bag_next")


## 筛选回第一页，消耗品和材料来自现有空类别。
func _pick_filter(index: int) -> void:
	_reset_bag_selection(0)
	_filter = index
	_bag_needs_data = true
	_refresh_bag()


## 整理只影响会话内排序，保持当前位置的页号。
func _sort_inventory() -> void:
	_reset_bag_selection(_page)
	_sorted = true
	_bag_needs_data = true
	_refresh_bag()


## 翻页保持已有数据投影，避免重新读取背包和新建格子。
func _change_page(step: int) -> void:
	_reset_bag_selection(_page + step)
	_bind_bag_cells()


## 切换背包页或筛选时，旧格子的拖拽和比较都失效。
func _reset_bag_selection(page: int) -> void:
	_cancel_drag()
	_clear_comparison()
	_drag_revision += 1
	_page = page


## 背包读取未穿戴装备，已保存的换装或领奖发生后重绑现有格子。
func _refresh_bag() -> void:
	if _filter < 2:
		_bag_rows = roster.inventory_view(_sorted)
	else:
		_bag_rows.clear()
	_bag_needs_data = false
	_bind_bag_cells()


## 重绑本页格子的图标和装备提示；空格跳过键盘焦点，仅多页时显示分页控件。
func _bind_bag_cells() -> void:
	var pages := maxi(1, ceili(_bag_rows.size() / float(PAGE_SIZE)))
	_page = clampi(_page, 0, pages - 1)
	for i in _cells.size():
		var row := _row_at(i)
		var cell := _cells[i]
		cell.disabled = row.is_empty()
		cell.focus_mode = Control.FOCUS_NONE if row.is_empty() else Control.FOCUS_ALL
		cell.icon = _atlas.get(row.get("slot", ""))
		_set_item_tip(cell, "" if row.is_empty() else roster.equipment_tooltip(row["id"], row["slot"]))
	for i in _filters.size():
		_filters[i].add_theme_stylebox_override("normal", _styles["selected" if i == _filter else "button"])
	_counter.text = "%d 件物品" % _bag_rows.size()
	_previous.visible = pages > 1
	_page_label.visible = pages > 1
	_next.visible = pages > 1
	_page_label.text = "%d / %d" % [_page + 1, pages]
	_previous.disabled = _page == 0
	_next.disabled = _page + 1 == pages
	_empty_filter.visible = _bag_rows.is_empty()
	_empty_filter.text = ["背包暂无装备", "背包暂无装备", "暂无消耗品", "暂无材料"][_filter]
	_focus_bag()


## 没有可用焦点时从本页第一件装备开始，关闭比较后也能继续键盘浏览。
func _focus_bag() -> void:
	if _windows.has("bag") and _comparison.is_empty() and not _cells[0].disabled and get_viewport().gui_get_focus_owner() == null:
		_cells[0].grab_focus()


## 当前页之外与空格统一视为空，避免旧格索引指向新物品。
func _row_at(index: int) -> Dictionary:
	var absolute := _page * PAGE_SIZE + index
	return _bag_rows[absolute] if absolute < _bag_rows.size() else {}


## 点背包装备走同一比较入口，默认查看目标为已选择角色或队长。
func _inventory_clicked(index: int) -> void:
	var row := _row_at(index)
	if row.is_empty():
		return
	_start_comparison(row["id"], row["slot"], _bag.position + _cells[index].position)


## 原生拖拽只由已拥有的未穿装备发起，负载保存来源页、成员及当前交互版本。
func _drag_data(_position: Vector2, index: int) -> Variant:
	var row := _row_at(index)
	if not _windows.has("role") or row.is_empty() or not roster.can_preview(_target, row["id"], row["slot"]):
		return null
	_clear_comparison()
	var icon := TextureRect.new()
	icon.texture = _atlas[row["slot"]]
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cells[index].set_drag_preview(icon)
	return {"owner": get_instance_id(), "revision": _drag_revision, "target": _target, "id": row["id"]}


## Godot 原生落点检查只读，同时复核当前成员、窗口版本、槽位与持有状态。
func _can_drop(_position: Vector2, data: Variant, slot_id: String) -> bool:
	return data is Dictionary and data.get("owner") == get_instance_id() and data.get("revision") == _drag_revision \
		and data.get("target") == _target and _windows.has("role") and _windows.has("bag") \
		and roster.can_preview(_target, String(data.get("id", "")), slot_id)


## 合法拖放只投递比较请求，保存需要独立确认。
func _drop(position: Vector2, data: Variant, slot_id: String) -> void:
	if _can_drop(position, data, slot_id):
		_start_comparison(data["id"], slot_id, _role.position + Vector2(0, 210))


## 点选与拖放复用同一预览，键盘焦点落在取消，确认仍需要明确操作。
func _start_comparison(id: String, slot_id: String, origin: Vector2) -> void:
	if not roster.can_preview(_target, id, slot_id):
		var row := roster.service.table.item(id)
		var hint := "该装备不适用于当前角色或槽位"
		if row.get("class_id") == _target and row.get("slot") == slot_id:
			hint = "该装备已穿戴"
		notice.emit(hint)
		return
	_clear_comparison()
	_slot = slot_id
	if _windows.has("role"):
		_refresh_candidates()
	_comparison = roster.preview(_target, id)
	if _compare == null:
		_build_compare()
	var current: Dictionary = _comparison["current"]
	var item: Dictionary = _comparison["item"]
	_compare_title.text = "%s · 换装比较" % _comparison["slot_name"]
	var current_set := " · " + String(current["set_name"]) if not String(current["set_name"]).is_empty() else ""
	var next_set := " · " + String(item["set_name"]) if not String(item["set_name"]).is_empty() else ""
	_compare_items.text = "当前　%s\n%s%s\n候选　%s\n%s%s" % [current["name"], current["source"], current_set, item["name"], item["source"], next_set]
	_compare_text.text = String(_comparison["text"])
	_compare_scroll.scroll_vertical = 0
	_request_origin = origin
	_compare.show()
	move_child(_compare, -1)
	_layout()
	(_compare.get_node("equip_cancel") as Button).grab_focus()


## 复用单个比较窗口，正文独立滚动，底栏提供鼠标和键盘操作。
func _build_compare() -> void:
	_compare = _panel(self, Rect2(Vector2.ZERO, COMPARE_SIZE), "tooltip", "equipment_compare")
	_compare_title = _label(_compare, Rect2(), "", 22, GOLD)
	_compare_title.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_compare_title.offset_left = 16
	_compare_title.offset_right = -16
	_compare_title.offset_top = 12
	_compare_title.offset_bottom = 44

	var column := _scroll_column(_compare, Rect2(), "equip_compare_scroll")
	column.add_theme_constant_override("separation", 8)
	_compare_scroll = column.get_parent() as ScrollContainer
	_compare_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_compare_scroll.offset_left = 16
	_compare_scroll.offset_right = -16
	_compare_scroll.offset_top = 52
	_compare_scroll.offset_bottom = -55
	_compare_items = _label(column, Rect2(), "", 16)
	_compare_items.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_compare_text = _label(column, Rect2(), "", 16, GOLD, "preview_text")
	_compare_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var cancel := _button(_compare, Rect2(), "取消", _clear_comparison, "equip_cancel")
	cancel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	cancel.offset_left = 16
	cancel.offset_right = 136
	cancel.offset_top = -45
	cancel.offset_bottom = -12
	cancel.focus_mode = Control.FOCUS_ALL
	cancel.focus_next = NodePath("../equip_confirm")
	cancel.focus_previous = cancel.focus_next
	var confirm := _button(_compare, Rect2(), "确认装备", _confirm, "equip_confirm")
	confirm.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	confirm.offset_left = -136
	confirm.offset_right = -16
	confirm.offset_top = -45
	confirm.offset_bottom = -12
	confirm.focus_mode = Control.FOCUS_ALL
	confirm.focus_next = NodePath("../equip_cancel")
	confirm.focus_previous = confirm.focus_next


## 取消比较同步撤销旧重试，背包开着时归还键盘入口。
func _clear_comparison() -> void:
	if _comparison.is_empty():
		return
	_comparison = {}
	_compare.hide()
	_focus_bag()
	comparison_changed.emit()


## 装备动作交上层共用事务与错误栏，确认前比较层保持可见。
func _confirm() -> void:
	if not _comparison.is_empty():
		equip_requested.emit(_comparison)


## 保存成功或失效后清除预览，保留选中的装备槽和背包页。
func finish_comparison() -> void:
	_clear_comparison()


## 非换装整备操作也走已有事务回调，避免旧比较在新快照上继续确认。
func _save_action(action: Callable, success: String) -> void:
	_clear_comparison()
	run_action.call(action, success)


## 离开整备前收回比较和拖拽，窗口切换仍由场景的顶层门禁处理。
func _route(kind: String) -> void:
	_cancel_drag()
	_clear_comparison()
	route_requested.emit(kind)


## 只清空角色的变动区，固定角色架、背包格和比较框不销毁。
func _clear(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()
