extends Node
## 酒馆界面：常驻队伍与功能栏、招募和出征面板，以及共享整备门禁的角色与背包。
## 数据和规则都在 TavernRoster（背后是 P2 的存档服务）；这里只摆控件、把按钮接到 roster 的动作上。
## 面板开关走逻辑层（TavernSim）：这里不改 sim，只发信号请求，场景脚本去调 sim.open_panel / close_panel。
## 每次改动都是一次存档提交；写失败时数据回到改前，面板顶上出现「未保存，本次修改未生效」和重试。

const TavernRoster := preload("res://scripts/tavern/tavern_roster.gd")
const TavernLoadoutUi := preload("res://scenes/ui/tavern_loadout_ui.gd")
const CjkFont := preload("res://scenes/ui/cjk_font.gd")
const BattleConfig := preload("res://scripts/battle/battle_config.gd")
const SortieSession := preload("res://scripts/tavern/sortie_session.gd")

signal open_requested(kind: String)
signal close_requested
signal party_changed
signal notice(text: String)
## 确认出征成功（最新配置已保存）：场景据此锁定名单并加载战斗。
signal sortie_confirmed(roster_list: Array)
signal retry_load_requested

const PANEL_RECT := Rect2(360, 80, 1200, 860)
const TITLE := {"recruit": "招募伙伴", "sortie": "准备出征"}
const FAIL_TEXT := "未保存，本次修改未生效"
const FORMAL_TALENT_TEXT := "旧天赋保留选择，本批不生效"
const FORMAL_SET_TEXT := "两件套仅使各自 Q 的原始伤害或治疗量 +5%"
const REASON_TEXT := {
	"already_recruited": "已经在队伍里了",
	"no_free_slot": "队伍已满（4/4）",
	"edge": "已经在边缘，不能再移动",
	"not_owned": "还没有这件装备",
	"stale_preview": "装备或角色状态已变，请重新比较",
	"busy": "正在保存，请稍等",
	"blocked": "前置检查未通过",
	"class_complete": "该职业的奖励已经齐了，请换一个职业",
}
const GOOD := Color("7ad07a")
const BAD := Color("e07a6a")
const DIM := Color(1, 1, 1, 0.6)

var roster: TavernRoster
var _layer_root: Control
var _shared_theme: Theme
var _column: VBoxContainer
var _prepare_status: PanelContainer
var _loadout: TavernLoadoutUi
var _hud: Control
var _hud_party: VBoxContainer
var _backdrop: ColorRect
var _panel: PanelContainer
var _title: Label
var _banner_box: HBoxContainer
var _body: VBoxContainer

var _kind: String = ""
var _next_target := ""
var _next_window := ""
var _next_return := false
var _formal_skills_cache: Dictionary = {}
var _last_party_slots: Array = []
var _sortie_mode: String = "main"
var _locked_roster: Array = []
var _load_state: String = ""
var _load_reason: String = ""
var _banner: Dictionary = {}
var _busy: bool = false
var _dirty: bool = false
var _data_changed := true


## 初始化共享字体和常驻控件，整备内容首次打开时建立。
func setup(tavern_roster: TavernRoster) -> void:
	roster = tavern_roster
	_shared_theme = Theme.new()
	_shared_theme.default_font = CjkFont.get_font()
	_shared_theme.default_font_size = 20
	_build_panel_layer(_shared_theme)
	_build_hud_layer(_shared_theme)
	_set_panel_visible(false)
	mark_dirty()


# ── 搭骨架 ──

## 建招募和出征的共用窗口，保存失败栏可在整备时移到双窗上方。
func _build_panel_layer(theme: Theme) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = theme
	layer.add_child(root)
	_layer_root = root
	_backdrop = ColorRect.new()
	_backdrop.name = "backdrop"
	_backdrop.color = Color(0, 0, 0, 0.4)
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_backdrop)
	_panel = PanelContainer.new()
	_panel.name = "panel"
	_panel.position = PANEL_RECT.position
	_panel.custom_minimum_size = PANEL_RECT.size
	_panel.size = PANEL_RECT.size
	_panel.clip_contents = true
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = Color("1b1410")
	style.border_color = Color(1, 1, 1, 0.35)
	style.set_border_width_all(3)
	style.set_content_margin_all(18)
	_panel.add_theme_stylebox_override("panel", style)
	root.add_child(_panel)
	_column = VBoxContainer.new()
	_column.add_theme_constant_override("separation", 8)
	_panel.add_child(_column)
	var header := HBoxContainer.new()
	_column.add_child(header)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 34)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title)
	# 加载期间屏蔽关闭，避免中断已锁定的出征流程。
	var close := _button(header, "关闭", func() -> void:
		if _load_state != "loading":
			close_requested.emit(), "panel_close")
	close.custom_minimum_size = Vector2(96, 44)
	_banner_box = HBoxContainer.new()
	_banner_box.name = "banner"
	_column.add_child(_banner_box)
	_body = VBoxContainer.new()
	_body.name = "body"
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 10)
	_column.add_child(_body)
	_prepare_status = PanelContainer.new()
	_prepare_status.position = Vector2(707, 139)
	_prepare_status.custom_minimum_size = Vector2(506, 48)
	_prepare_status.visible = false
	_prepare_status.add_theme_stylebox_override("panel", style)
	_layer_root.add_child(_prepare_status)


## 底栏独立提供角色与背包开关；旧队伍栏仍可直接查看成员。
func _build_hud_layer(theme: Theme) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	_hud = Control.new()
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.theme = theme
	layer.add_child(_hud)
	var caption := Label.new()
	caption.text = "队伍"
	caption.position = Vector2(16, 110)
	caption.add_theme_color_override("font_color", DIM)
	_hud.add_child(caption)
	_hud_party = VBoxContainer.new()
	_hud_party.name = "party_bar"
	_hud_party.position = Vector2(16, 144)
	_hud.add_child(_hud_party)
	var bar := HBoxContainer.new()
	bar.name = "function_bar"
	bar.position = Vector2(960 - 358, 996)
	bar.add_theme_constant_override("separation", 12)
	_hud.add_child(bar)
	for pair: Array in [["recruit", "招募伙伴"], ["role", "角色"], ["bag", "背包"], ["sortie", "出征准备"]]:
		var kind := String(pair[0])
		var btn := _button(bar, String(pair[1]), _open_from_hud.bind(kind), "hud_" + kind)
		btn.custom_minimum_size = Vector2(170, 56)


## 任一顶层面板保留遮罩；整备只显示两个子窗。
func _set_panel_visible(shown: bool) -> void:
	_backdrop.visible = shown
	_panel.visible = shown and _kind != "prepare"


# ── 控件小工具 ──

## 保留原pressed业务绑定；诊断只旁听真实GUI与pressed，不消费或重发输入。
func _button(parent: Node, text: String, action: Callable, node_name: String = "", disabled: bool = false) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.disabled = disabled
	if node_name != "":
		btn.name = node_name
	btn.pressed.connect(action)
	btn.gui_input.connect(_diagnostic_gui.bind(btn))
	btn.pressed.connect(_diagnostic_pressed.bind(btn))
	parent.add_child(btn)
	return btn


## 只记录按钮事件边沿，忽略高频motion，保留按钮局部坐标及来源未知事实。
func _diagnostic_gui(event: InputEvent, button: Button) -> void:
	if event is InputEventMouseButton:
		preload("res://scripts/tavern/tavern_events.gd").diagnostic("ui_mouse_button", {"control": String(button.name), "event_id": event.get_instance_id(), "pressed": event.pressed, "button": event.button_index, "position": str(event.position), "window_id": event.window_id, "origin": "unknown"})


## 真实pressed信号旁听；不自行触发业务动作或改变原连接执行顺序。
func _diagnostic_pressed(button: Button) -> void:
	preload("res://scripts/tavern/tavern_events.gd").diagnostic("ui_pressed", {"control": String(button.name)})


func _label(parent: Node, text: String, size: int = 20, color: Color = Color.WHITE) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	if parent is VBoxContainer:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func _vbox(parent: Node, width: float = 0.0, node_name: String = "") -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	if width > 0.0:
		box.custom_minimum_size = Vector2(width, 0)
	if node_name != "":
		box.name = node_name
	parent.add_child(box)
	return box


func _hbox(parent: Node, node_name: String = "") -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	if node_name != "":
		box.name = node_name
	parent.add_child(box)
	return box


func _clear(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()


func find_button(node_name: String) -> Button:
	return get_tree().root.find_child(node_name, true, false) as Button if is_inside_tree() else null


# ── 与场景对接 ──

## 场景只在顶层面板事件到达时同步；子窗继续共享同一个 prepare。
func sync(kind: String) -> void:
	if kind == _kind:
		return
	if _kind == "prepare":
		_loadout.leave()
		_banner_box.reparent(_column, false)
		_column.move_child(_banner_box, 1)
		_prepare_status.hide()
	_kind = kind
	_banner = {}
	_load_state = ""
	if kind == "prepare":
		_show_loadout()
	if kind == "sortie":
		_sortie_mode = "main"
	_set_panel_visible(not kind.is_empty())
	_queue_refresh()


## 双窗独立复用，失败栏沿用原按钮及事务重试逻辑。
func _show_loadout() -> void:
	if _loadout == null:
		_loadout = TavernLoadoutUi.new()
		_layer_root.add_child(_loadout)
		_loadout.setup(roster, _shared_theme, _run, _formal_skill_text)
		_loadout.closed_all.connect(close_requested.emit)
		_loadout.route_requested.connect(_loadout_route)
		_loadout.notice.connect(notice.emit)
		_loadout.comparison_changed.connect(_clear_equip_retry)
		_loadout.equip_requested.connect(_confirm_equip)
	_banner_box.reparent(_prepare_status, false)
	_layer_root.move_child(_prepare_status, -1)
	_loadout.enter(_next_window, _next_target, _next_return)
	_next_window = ""
	_next_target = ""
	_next_return = false


## Esc 先处理整备内层和出征子页，再交现有场景门禁关闭顶层面板。
func handle_escape() -> bool:
	if _load_state == "loading":
		return true
	if _load_state == "failed":
		return false
	if _kind == "prepare":
		return _loadout.escape()
	if _kind == "sortie" and _sortie_mode != "main":
		_sortie_mode = "main"
		_queue_refresh()
		return true
	return false


## 场景告诉界面加载战斗的进度：loading / failed / ""。
func set_load_state(state: String, reason: String) -> void:
	_load_state = state
	_load_reason = reason
	_queue_refresh()


## 兼容现有单次数据刷新入口；包括事务提交、领奖和验收夹具。
func mark_dirty() -> void:
	_data_changed = true
	_queue_refresh()


## 将同一个操作产生的多个通知合并，避免在按钮输入回调内拆它自己的节点。
func _queue_refresh() -> void:
	if _dirty:
		return
	_dirty = true
	_flush_refresh.call_deferred()


## 仅由面板或数据变化驱动刷新，不挂任何逐帧回调。
func _flush_refresh() -> void:
	_dirty = false
	_rebuild()


## 测试和反馈读取失败栏状态。
func has_failure_banner() -> bool:
	return not _banner.is_empty()


## 底栏可切顶层页面，也可在保留整备门禁时独立开关双窗。
func _open_from_hud(kind: String) -> void:
	if _load_state == "loading":
		return
	if kind in ["role", "bag"]:
		if _kind == "prepare":
			_loadout.open_window(kind, "", true)
		else:
			_next_window = kind
			open_requested.emit("prepare")
		return
	open_requested.emit(kind)


## 队伍栏与出征准备共用成员入口，只有出征入口记录返回路径。
func _open_prepare_for(class_id: String, from_kind: String = "") -> void:
	if _load_state == "loading":
		return
	if _kind == "prepare":
		_loadout.open_window("role", class_id)
		return
	_next_target = class_id
	_next_window = "role"
	_next_return = from_kind == "sortie"
	open_requested.emit("prepare")


## 整备内部返回、去招募和去出征都经过原顶层信号。
func _loadout_route(kind: String) -> void:
	open_requested.emit(kind)


## 比较取消时移除属于它的重试，其他动作的失败栏沿用原生命周期。
func _clear_equip_retry() -> void:
	if _banner.get("equip", false):
		_banner = {}
		_queue_refresh()


## 确认和重试共用同一快照，过期时停止重试并要求重新比较。
func _confirm_equip(comparison: Dictionary) -> void:
	var action := _apply_equip.bind(comparison)
	var result := _run(action, "已装备 " + String(comparison["item"]["name"]))
	if result.get("reason") == "write_failed":
		_banner["equip"] = true


## 写失败保留比较窗，成功或上下文失效时收回比较。
func _apply_equip(comparison: Dictionary) -> Dictionary:
	var result := roster.equip_preview(comparison)
	if result.get("reason") != "write_failed":
		_loadout.finish_comparison()
	return result


# ── 动作：全部走存档服务，写失败给重试 ──

## 执行一次已有事务，在失败时保留原动作、提示及回调供显式重试。
func _run(action: Callable, ok_text: String = "", on_ok: Callable = Callable()) -> Dictionary:
	if _busy:
		return {"ok": false, "reason": "busy"}
	_busy = true
	var result: Dictionary = action.call()
	_busy = false
	if bool(result.get("ok", false)):
		_banner = {}
		if ok_text != "":
			notice.emit(ok_text)
		if on_ok.is_valid():
			on_ok.call(result)
		party_changed.emit()
	elif String(result.get("reason", "")) == "write_failed":
		_banner = {"retry": action, "ok_text": ok_text, "on_ok": on_ok, "equip": _banner.get("equip", false) and _banner.get("retry") == action}
	else:
		var reason := String(result.get("reason", ""))
		notice.emit(String(REASON_TEXT.get(reason, "操作未生效（%s）" % reason)))
	_queue_refresh()
	return result


func _retry() -> void:
	var failed := _banner
	if failed.is_empty():
		return
	_run(failed["retry"] as Callable, String(failed["ok_text"]), failed["on_ok"] as Callable)


# ── 重摆 ──

## 按顶层面板更新当前内容；双窗内部自行重绑受影响的控件。
func _rebuild() -> void:
	var data_changed := _data_changed
	_data_changed = false
	if data_changed:
		var slots := roster.slots_view()
		if slots != _last_party_slots:
			_last_party_slots = slots
			_rebuild_hud()
	if _loadout != null and (_kind == "prepare" or data_changed):
		_loadout.refresh(data_changed)
	if _kind.is_empty():
		return
	_rebuild_banner()
	if _kind == "prepare":
		return
	_title.text = String(TITLE.get(_kind, _kind))
	_clear(_body)
	match _kind:
		"recruit":
			_build_recruit()
		"sortie":
			_build_sortie()


func _rebuild_hud() -> void:
	_clear(_hud_party)
	for slot: Dictionary in roster.slots_view():
		var class_id := String(slot["class_id"])
		var number := int(slot["number"])
		if class_id == "":
			var empty := _button(_hud_party, "%d  空位 ＋招募" % number, func() -> void: _open_from_hud("recruit"), "party_slot_%d" % number)
			empty.custom_minimum_size = Vector2(180, 44)
			empty.modulate = Color(1, 1, 1, 0.6)
		else:
			var text := "%d  %s%s" % [number, String(slot["name"]), "  ★队长" if bool(slot["captain"]) else ""]
			var member := _button(_hud_party, text, func() -> void: _open_prepare_for(class_id), "party_slot_%d" % number)
			member.custom_minimum_size = Vector2(180, 44)
			member.modulate = (slot["color"] as Color).lerp(Color.WHITE, 0.55)


## 普通面板内嵌失败栏，整备的同一失败栏显示在两个窗口上方。
func _rebuild_banner() -> void:
	_prepare_status.visible = _kind == "prepare" and not _banner.is_empty()
	_clear(_banner_box)
	if _banner.is_empty():
		return
	var text := _label(_banner_box, FAIL_TEXT, 22, BAD)
	text.name = "banner_text"
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(_banner_box, "重试", _retry, "banner_retry")


# ── 招募面板 ──

func _build_recruit() -> void:
	var count := roster.party_count()
	var line := "当前 %d/4 人" % count + ("，可出征" if count >= 1 else "，招募第一名队员后队长会出现在酒馆里")
	_label(_body, line, 22, GOOD if count >= 1 else Color(1, 0.9, 0.6)).name = "recruit_summary"
	var row := _hbox(_body, "recruit_cards")
	var buttons := _hbox(_body, "recruit_buttons")
	for class_id: String in roster.service.table.class_ids:
		var card := roster.class_card(class_id)
		var col := _vbox(row, 290, "card_" + class_id)
		var name_label := _label(col, String(card["name"]), 30, roster.class_color(class_id).lerp(Color.WHITE, 0.4))
		name_label.name = "card_name"
		_label(col, "生命 %d　护甲 %d　魔抗 %d　移速 %d" % [card["max_hp"], card["armor"], card["magic_resist"], card["speed"]], 17, DIM)
		_label(col, "资源：%s" % String(card["resource"]), 17, DIM)
		_label(col, String(card["attack"]), 17, DIM)
		for skill: Dictionary in card["skills"]:
			_label(col, "[%s] %s\n    %s" % [skill["key"], skill["name"], skill["text"]], 17)
		var joined := bool(card["recruited"])
		var full := roster.party_count() >= 4
		var text := "已加入" if joined else ("队伍已满" if full else "加入队伍")
		var btn := _button(buttons, text, func() -> void: _recruit(class_id), "recruit_" + class_id, joined or full)
		btn.custom_minimum_size = Vector2(280, 52)


func _recruit(class_id: String) -> void:
	var first := roster.party_count() == 0
	var label := roster.class_name_of(class_id)
	var text := "%s 已加入队伍" % label + ("，队长出现在酒馆里" if first else "")
	_run(func() -> Dictionary: return roster.service.recruit(class_id), text)


## 从战斗配表或正式资源读取槽位名称，读取正式资源失败时明确提示。
func _formal_skill_text(spec_id: String, separator: String = "　") -> String:
	if spec_id == BattleConfig.MAGE_FROST:
		return separator.join(roster.frost_skill_names())
	if not _formal_skills_cache.has(spec_id):
		var resolved := BattleConfig.resolve_spec(BattleConfig.load_skill_catalog(), spec_id)
		if not resolved["problems"].is_empty():
			return "正式专精技能暂不可用"
		var slots: Dictionary = resolved["slots"]
		var lines := PackedStringArray()
		for key: String in ["q", "w", "e", "r"]:
			var skill: Dictionary = slots[key]
			lines.append("%s %s" % [key.to_upper(), skill.get("name", "空槽")])
		_formal_skills_cache[spec_id] = lines
	return separator.join(_formal_skills_cache[spec_id])


# ── 出征面板 ──

## 加载和重试使用出征锁定的阵容与专精，确认前显示实时整备状态。
func _build_sortie() -> void:
	if _sortie_mode == "reward":
		_build_reward()
		return
	var locked := _sortie_mode == "locked"
	var slots: Array = SortieSession.locked.get("slots", []) if locked else roster.service.battle_slots()
	var mage_spec := String(SortieSession.locked.get("mage_spec", "mage.fire")) if locked else roster.service.mage_spec()
	var specs := BattleConfig.formal_specs(slots, mage_spec)
	if not specs.is_empty() and mage_spec != BattleConfig.MAGE_FROST:
		_label(_body, "%s；%s" % [FORMAL_TALENT_TEXT, FORMAL_SET_TEXT], 18, DIM).name = "formal_sortie_rules"
	if locked:
		_build_locked(specs, mage_spec)
	else:
		_build_sortie_main(specs, mage_spec)


## 在出战行展示正式专精或寒霜的技能，便于确认出征前核对。
func _build_sortie_main(specs: Array, mage_spec: String) -> void:
	var view := roster.sortie_view()
	var stage: Dictionary = view["stage"]
	var cols := _hbox(_body, "sortie_cols")
	var left := _vbox(cols, 520, "stage_info")
	_label(left, String(stage["name"]), 30)
	_label(left, "目标：%s" % String(stage["goal"]), 20)
	var notes: Array = stage["enemy_notes"]
	if notes.is_empty():
		_label(left, "敌人：%s" % String(stage["enemies"]), 20)
	else:
		_label(left, "敌人", 20)
		for note: String in notes:
			_label(left, "· %s" % note, 18)
	for line: String in stage["mechanics"]:
		_label(left, "提示：%s" % line, 18, Color(0.95, 0.85, 0.55))
	_label(left, "奖励：%s" % String(stage["reward"]), 20, DIM)
	var right := _vbox(cols, 600, "party_summary")
	_label(right, "出战队伍", 24)
	for entry: Dictionary in view["party"]:
		var row := _hbox(right, "sortie_row_%d" % int(entry["number"]))
		var class_id := String(entry["class_id"])
		if class_id == "":
			var empty := _label(row, "%d  空位" % int(entry["number"]), 20, DIM)
			empty.custom_minimum_size = Vector2(500, 0)
			continue
		var text := "%d  %s%s　%s　天赋 %s" % [entry["number"], entry["name"], " ★" if bool(entry["captain"]) else "", entry["set_text"], entry["talent"]]
		var info := _label(row, text, 20, BAD if bool(entry["flagged"]) else Color.WHITE)
		info.custom_minimum_size = Vector2(470, 0)
		_button(row, "整备", func() -> void: _open_prepare_for(class_id, "sortie"), "sortie_prepare_%d" % int(entry["number"]))
		var spec_id := roster.display_spec(class_id, specs, int(entry["slot"]), mage_spec)
		if not spec_id.is_empty():
			_label(right, _formal_skill_text(spec_id), 17, DIM).name = "formal_sortie_skills_%d" % int(entry["number"])
	_label(right, String(view["hint"]), 16, DIM)
	_label(_body, String(view["summary"]), 22, GOOD if bool(view["ok"]) else Color(1, 0.9, 0.6)).name = "sortie_summary"
	for blocker: Dictionary in view["blockers"]:
		var row := _hbox(_body, "blocker_" + String(blocker["code"]))
		_label(row, String(blocker["text"]), 20, BAD)
		var action := String(blocker["action"])
		var class_id := String(blocker["class_id"])
		_button(row, String(blocker["action_text"]), func() -> void: _blocker_action(action, class_id), "blocker_action_" + String(blocker["code"]))
	var confirm := _button(_body, "确认出征", _confirm_sortie, "sortie_confirm", not bool(view["ok"]))
	confirm.custom_minimum_size = Vector2(260, 56)


## 出征前置问题的入口保留原子页和返回路径。
func _blocker_action(action: String, class_id: String) -> void:
	match action:
		"recruit":
			open_requested.emit("recruit")
		"claim":
			_sortie_mode = "reward"
			_queue_refresh()
		"prepare":
			_open_prepare_for(class_id if class_id != "" else roster.inspected_class(), "sortie")


func _confirm_sortie() -> void:
	_run(func() -> Dictionary: return roster.confirm_sortie(), "", func(result: Dictionary) -> void:
		_locked_roster = result["roster"]
		_sortie_mode = "locked"
		_load_state = "loading"
		sortie_confirmed.emit(_locked_roster))


## 加载失败留在已锁定名单，技能说明使用锁定时的槽位和专精。
func _build_locked(specs: Array, mage_spec: String) -> void:
	_label(_body, "前置检查通过，最新配置已保存", 28, GOOD).name = "locked_title"
	_label(_body, "已锁定的出战名单（按战斗快捷键 1–4 顺序）：", 20, DIM)
	for entry: Dictionary in _locked_roster:
		_label(_body, "%d  %s%s　%s　天赋 %s" % [entry["slot"], entry["name"], " ★队长" if bool(entry["captain"]) else "", entry["set_text"], entry["talent"]], 22)
		var spec_id := roster.display_spec(entry["class_id"], specs, int(entry["slot"]) - 1, mage_spec)
		if not spec_id.is_empty():
			_label(_body, _formal_skill_text(spec_id), 17, DIM).name = "formal_sortie_skills_%d" % int(entry["slot"])
	if _load_state == "loading":
		_label(_body, "正在前往 %s …" % String(roster.stage_view()["name"]), 26, Color(1, 0.9, 0.6)).name = "loading_text"
	elif _load_state == "failed":
		_label(_body, "加载失败：%s" % _load_reason, 24, BAD).name = "load_failed_text"
		var row := _hbox(_body, "load_failed_row")
		_button(row, "重试", func() -> void: retry_load_requested.emit(), "load_retry")
		_button(row, "返回酒馆", func() -> void: close_requested.emit(), "load_back_tavern")
	else:
		_button(_body, "返回出征准备", _back_to_main, "locked_back")


func _build_reward() -> void:
	_label(_body, "领取战利品：先选职业，再选一件还没拥有的装备", 24)
	for entry: Dictionary in roster.reward_view():
		var class_id := String(entry["class_id"])
		var row := _hbox(_body, "reward_" + class_id)
		var title := _label(row, String(entry["name"]), 22)
		title.custom_minimum_size = Vector2(120, 0)
		if (entry["items"] as Array).is_empty():
			_label(row, "已经齐了，请换一个职业", 18, DIM)
		for item: Dictionary in entry["items"]:
			var item_id := String(item["id"])
			_button(row, "%s（%s）" % [item["name"], item["slot_name"]], func() -> void: _claim(class_id, item_id), "claim_" + item_id)
	_button(_body, "返回", _back_to_main, "reward_back")


func _claim(class_id: String, item_id: String) -> void:
	_run(func() -> Dictionary: return roster.service.claim(class_id, item_id), "已领取 %s" % roster.item_name(item_id), func(_r: Dictionary) -> void: _sortie_mode = "main")


## 关闭领奖子页后重新读取已有出征摘要。
func _back_to_main() -> void:
	_sortie_mode = "main"
	_queue_refresh()
