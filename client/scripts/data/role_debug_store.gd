extends RefCounted
## 调参的本地持久化与「回填到数据表」。
##
## 覆盖值按职业保存在独立文件 user://role_debug.json，不写正式存档；
## 大厅移速与战斗移速分列，移动动作倍率与 Spine 缩放跨场景共用。
## 回填只改目标 role_id 行里本次调过的列，其余单元格按原字节保留；
## 本机原子替换，Web 由用户选表、下载已回填副本，不冒充写盘。

signal writeback_finished(result: Dictionary)

const SAVE_PATH := "user://role_debug.json"
const SAVE_VERSION := 1
const COLUMNS: Array[String] = ["tavern_speed", "speed", "spine.run_speed", "spine.scale"]
const HEADER_LABELS := {
	"tavern_speed": "大厅移速",
	"speed": "战斗移速",
	"spine.run_speed": "移动动作倍率",
	"spine.scale": "Spine 缩放倍率",
}
# 合表后角色表只有这一份，不再探测旧 classes/enemies 文件名。
const COMMON_RELATIVE := "work/CapyTable/Common/role.csv"
const PATH_ENV := "CAPYTABLE_CLASSES_CSV"
## 回填只动当前场景调过的移速列；两处倍率跨场景共用，两边都写。
const TAVERN_COLUMNS: PackedStringArray = ["tavern_speed", "spine.run_speed", "spine.scale"]
const BATTLE_COLUMNS: PackedStringArray = ["speed", "spine.run_speed", "spine.scale"]
const WEB_POLL_SECONDS := 0.3
const WEB_POLL_LIMIT_SECONDS := 120.0

## role_id → {列名: 数值}，只存用户改过的字段。
var data: Dictionary = {}
## 最近一次本地写入失败的原因，空串表示成功。
var last_save_error := ""
## 显式覆盖的表格路径（测试或用户指定）；空串走默认定位。
var csv_path_override := ""
## 最近一次回填结果，供面板与日志读取。
var last_writeback: Dictionary = {}

var _web_pending_role := ""
var _web_pending_columns: PackedStringArray = []
var _web_elapsed := 0.0


## 读取本机覆盖，文件缺失或损坏都按「无覆盖」处理，不阻断场景。
func load_saved() -> void:
	data.clear()
	last_save_error = ""
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		last_save_error = "读取本地调参失败：%s" % error_string(FileAccess.get_open_error())
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		last_save_error = "本地调参文件格式不正确，已按无覆盖处理"
		return
	var roles: Variant = (parsed as Dictionary).get("roles", {})
	if typeof(roles) != TYPE_DICTIONARY:
		last_save_error = "本地调参缺少 roles 字段，已按无覆盖处理"
		return
	for role_id: Variant in (roles as Dictionary):
		var entry: Variant = (roles as Dictionary)[role_id]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var row := {}
		for column: String in COLUMNS:
			var value: Variant = (entry as Dictionary).get(column)
			if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
				var number := float(value)
				if is_finite(number):
					row[column] = number
		if not row.is_empty():
			data[String(role_id)] = row


## 按场景允许的列取覆盖，未提供的列一律不回填。
func _pick_columns(role_id: String, allowed: PackedStringArray) -> Dictionary:
	var out := {}
	var stored := override_for(role_id)
	for column: String in COLUMNS:
		if allowed.has(column) and stored.has(column):
			out[column] = stored[column]
	return out


## 该职业当前的全部覆盖，调用方只能读到副本。
func override_for(role_id: String) -> Dictionary:
	return (data.get(role_id, {}) as Dictionary).duplicate()


## 是否有任何已保存的覆盖。
func has_override(role_id: String) -> bool:
	return not (data.get(role_id, {}) as Dictionary).is_empty()


## 记录一次调参并立即落盘；写失败会回滚内存，避免界面显示「已保存」。
func set_value(role_id: String, column: String, value: float) -> bool:
	if not COLUMNS.has(column) or not is_finite(value):
		last_save_error = "无效的调参字段或数值"
		return false
	var previous: Variant = (data.get(role_id, {}) as Dictionary).get(column, null)
	var row: Dictionary = (data.get(role_id, {}) as Dictionary).duplicate()
	row[column] = value
	data[role_id] = row
	if _flush():
		return true
	# 回滚到写盘前的状态，界面提示以失败为准。
	if previous == null:
		row.erase(column)
	else:
		row[column] = previous
	if row.is_empty():
		data.erase(role_id)
	else:
		data[role_id] = row
	return false


## 清掉该职业的本地覆盖；正式存档与表文件都不动。
func clear_role(role_id: String) -> bool:
	if not data.has(role_id):
		return true
	var backup: Dictionary = data.duplicate(true)
	data.erase(role_id)
	if _flush():
		return true
	data = backup
	return false


## 回填入口：本机直接写表，Web 走用户选表 + 下载。
## columns 给定时只回填这些列；大厅传 TAVERN_COLUMNS、战斗传 BATTLE_COLUMNS。
func writeback(role_id: String, columns: PackedStringArray = []) -> Dictionary:
	var allowed := columns if not columns.is_empty() else PackedStringArray(COLUMNS)
	if OS.has_feature("web"):
		return _web_writeback_start(role_id, allowed)
	var result := _native_writeback(role_id, allowed)
	last_writeback = result
	writeback_finished.emit(result)
	return result


# ── 本地存储 ──

## 先写临时文件再替换，任何一步失败都保留原文件并记录原因。
func _flush() -> bool:
	last_save_error = ""
	var text := JSON.stringify({
		"version": SAVE_VERSION,
		"roles": data,
	}, "\t")
	var temp_path := SAVE_PATH + ".tmp"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		last_save_error = "写入本地调参失败：%s" % error_string(FileAccess.get_open_error())
		return false
	file.store_string(text)
	file.flush()
	file.close()
	var error := DirAccess.rename_absolute(temp_path, SAVE_PATH)
	if error != OK:
		DirAccess.remove_absolute(temp_path)
		last_save_error = "保存本地调参失败：%s" % error_string(error)
		return false
	return true


# ── 表格回填 ──

## 本机：读表 → 只改目标行 → 复核未被改动 → 原子替换。
func _native_writeback(role_id: String, allowed: PackedStringArray) -> Dictionary:
	var override := _pick_columns(role_id, allowed)
	if override.is_empty():
		return _result(true, "该职业没有调试改动，未写入表格", {"changed": []})
	var path := _resolve_path()
	if path.is_empty():
		var tried := PackedStringArray()
		for candidate: String in _candidate_paths():
			tried.append(candidate)
		return _result(false, "未找到角色表，已尝试：%s" % "、".join(tried))
	var text: Variant = _read_text(path)
	if text == null:
		return _result(false, "无法读取 %s：%s" % [path, error_string(FileAccess.get_open_error())])
	var prepared := _prepare_text(text, role_id, override)
	if not bool(prepared.get("ok", false)):
		return prepared
	var updated: String = prepared["text"]
	if updated == text:
		return _result(true, "表格已是目标值，无需改写", {"changed": prepared["changed"], "path": path})
	# 冲突检测：解析期间表格若被外部改写，宁可失败也不覆盖别人的改动。
	var current: Variant = _read_text(path)
	if current == null or current != text:
		return _result(false, "表格已被其他程序修改，请重新点一次回填", {"path": path})
	var error := _write_atomic(path, updated)
	if error != OK:
		return _result(false, "写入 %s 失败：%s" % [path, error_string(error)], {"path": path})
	return _result(true, "已回填 %s：%s（%s）" % [
		path.get_file(), role_id, _columns_text(prepared["changed"])
	], {"changed": prepared["changed"], "path": path})


## 兼容新旧表头，只为目标角色写入本次调过且参与导出的列。
func _prepare_text(text: String, role_id: String, override: Dictionary) -> Dictionary:
	var bom := "\uFEFF" if text.begins_with("\uFEFF") else ""
	var parsed := _parse_csv(text.substr(bom.length()))
	if parsed.has("error"):
		return _result(false, "表格格式不正确：%s" % parsed["error"])
	var records: Array = parsed["records"]
	if records.is_empty():
		return _result(false, "表格为空")
	var first_row: PackedStringArray = (records[0] as Dictionary)["cells"]
	var header_row := 0
	var header_cells := first_row
	if records.size() > 1:
		var candidate_cells: PackedStringArray = (records[1] as Dictionary)["cells"]
		var candidate := PackedStringArray()
		for raw: String in candidate_cells:
			candidate.append(_decode(raw))
		# 老表的数据行不会同时包含角色键、阵营和移速这三个字段名。
		if candidate.has("role_id") and candidate.has("role_type") and candidate.has("speed"):
			header_cells = candidate_cells
			header_row = 1
	var first_data_row := header_row + 1
	var types := PackedStringArray()
	if header_row == 1:
		if records.size() < 3:
			return _result(false, "表头缺少第三行类型")
		types = (records[2] as Dictionary)["cells"]
		if first_row.size() != header_cells.size() or types.size() != header_cells.size():
			return _result(false, "注释、字段名和类型行的列数不一致")
		first_data_row = 3
	var header := PackedStringArray()
	for raw: String in header_cells:
		header.append(_decode(raw))
	var index := {}
	for position in header.size():
		var name: String = header[position]
		if not COLUMNS.has(name) and name != "role_id" and name != "role_type":
			continue
		if header_row == 1:
			var comment := _decode(first_row[position])
			# 过滤标记与导表一致，避免向已经停用的列回填数据。
			if comment.begins_with("#") or comment.begins_with("*") or _decode(types[position]) == "not":
				continue
		if index.has(name):
			return _result(false, "表头列重复：%s" % name)
		index[name] = position
	var required: Array[String] = ["role_id", "role_type"]
	required.append_array(COLUMNS)
	var missing := PackedStringArray()
	for name: String in required:
		if not index.has(name):
			missing.append(name)
	if not missing.is_empty():
		return _result(false, "表头缺少列：%s" % "、".join(missing))

	var matched: Array[int] = []
	for row_index in range(first_data_row, records.size()):
		var cells: PackedStringArray = (records[row_index] as Dictionary)["cells"]
		var position: int = index["role_id"]
		if position < cells.size() and _decode(cells[position]) == role_id:
			matched.append(row_index)
	if matched.is_empty():
		return _result(false, "表中找不到角色行：%s" % role_id)
	if matched.size() > 1:
		return _result(false, "角色行重复：%s 出现 %d 次，未改写表格" % [role_id, matched.size()])
	# 合并表里同一列也用于敌人；回填只允许友方职业。
	var kind_cells: PackedStringArray = (records[matched[0]] as Dictionary)["cells"]
	var kind_position: int = index["role_type"]
	var kind := _decode(kind_cells[kind_position]) if kind_position < kind_cells.size() else ""
	if kind != "ally":
		return _result(false, "只能回填友方职业：%s 的 role_type=%s" % [role_id, kind if kind != "" else "空"])

	var changed := PackedStringArray()
	for column: String in COLUMNS:
		if not override.has(column):
			continue
		var value := float(override[column])
		if not is_finite(value):
			return _result(false, "数值不是有限数字：%s" % column)
		var cells: PackedStringArray = (records[matched[0]] as Dictionary)["cells"]
		var position: int = index[column]
		while cells.size() <= position:
			cells.append("")
		var formatted := _format_number(value)
		if cells[position] != formatted:
			changed.append(column)
		cells[position] = formatted
		(records[matched[0]] as Dictionary)["cells"] = cells
	if changed.is_empty():
		return {"ok": true, "text": text, "changed": changed}
	return {"ok": true, "text": bom + _join_csv(records), "changed": changed}


## 临时文件与目标同目录，成功后一次 rename，失败时原文件保持完整。
func _write_atomic(path: String, text: String) -> Error:
	var temp_path := path + ".capytable-tmp"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(text)
	file.flush()
	var expected := text.to_utf8_buffer().size()
	if file.get_length() != expected:
		file.close()
		DirAccess.remove_absolute(temp_path)
		return ERR_FILE_CANT_WRITE
	file.close()
	# 读回复核：打开失败或长度不符都当作未写完整，删掉临时文件、保留原表。
	var verify := FileAccess.open(temp_path, FileAccess.READ)
	if verify == null:
		DirAccess.remove_absolute(temp_path)
		return FileAccess.get_open_error()
	var written := verify.get_length()
	verify.close()
	if written != expected:
		DirAccess.remove_absolute(temp_path)
		return ERR_FILE_CANT_WRITE
	var error := DirAccess.rename_absolute(temp_path, path)
	if error != OK:
		DirAccess.remove_absolute(temp_path)
	return error


## 期望路径优先级：显式覆盖 → 环境变量 → 表仓 Common → 迁移前根目录。
func _candidate_paths() -> PackedStringArray:
	var out := PackedStringArray()
	if not csv_path_override.is_empty():
		out.append(csv_path_override)
	var env_path := OS.get_environment(PATH_ENV)
	if not env_path.is_empty():
		out.append(env_path)
	var home := OS.get_environment("HOME")
	if not home.is_empty():
		out.append(home.path_join(COMMON_RELATIVE))
	return out


func _resolve_path() -> String:
	for candidate: String in _candidate_paths():
		if FileAccess.file_exists(candidate):
			return candidate
	return ""


func _read_text(path: String) -> Variant:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var text := file.get_as_text()
	file.close()
	return text


## 最小表示：整数不带小数点，小数最多 10 位并去掉尾随零。
func _format_number(value: float) -> String:
	if is_equal_approx(value, roundf(value)) and absf(value) < 1e15:
		return str(int(roundf(value)))
	var text := "%.10f" % value
	while text.contains(".") and (text.ends_with("0") or text.ends_with(".")):
		text = text.left(text.length() - 1)
	return text


func _decode(raw: String) -> String:
	if raw.length() >= 2 and raw.begins_with("\"") and raw.ends_with("\""):
		return raw.substr(1, raw.length() - 2).replace("\"\"", "\"")
	return raw


## 解析成「原始单元格数组 + 行尾」，未改动的单元格按原字节写回。
func _parse_csv(text: String) -> Dictionary:
	var records: Array = []
	var cells := PackedStringArray()
	var cell := ""
	var quoted := false
	var index := 0
	var length := text.length()
	while index < length:
		var character := text[index]
		if quoted:
			if character == "\"":
				if index + 1 < length and text[index + 1] == "\"":
					cell += "\"\""
					index += 2
					continue
				quoted = false
			cell += character
			index += 1
			continue
		if character == "\"":
			quoted = true
			cell += character
			index += 1
			continue
		if character == ",":
			cells.append(cell)
			cell = ""
			index += 1
			continue
		if character == "\r" or character == "\n":
			var eol := character
			if character == "\r" and index + 1 < length and text[index + 1] == "\n":
				eol = "\r\n"
				index += 2
			else:
				index += 1
			cells.append(cell)
			cell = ""
			records.append({"cells": cells, "eol": eol})
			cells = PackedStringArray()
			continue
		cell += character
		index += 1
	if quoted:
		return {"error": "存在未闭合的引号"}
	if not cells.is_empty() or cell != "":
		cells.append(cell)
		records.append({"cells": cells, "eol": ""})
	return {"records": records}


func _join_csv(records: Array) -> String:
	var text := ""
	for record: Dictionary in records:
		var cells: PackedStringArray = record["cells"]
		text += ",".join(cells) + String(record["eol"])
	return text


func _columns_text(changed: PackedStringArray) -> String:
	var labels := PackedStringArray()
	for column: String in changed:
		labels.append(String(HEADER_LABELS.get(column, column)))
	return "、".join(labels)


func _result(ok: bool, message: String, extra: Dictionary = {}) -> Dictionary:
	var out := {"ok": ok, "message": message}
	for key: String in extra:
		out[key] = extra[key]
	return out


# ── Web ──

## 浏览器不能直接改本机文件：让用户选表，回填后下载副本并提示替换。
## 动态定义到 window 的函数不能直接经 JSObject 调用，改用全局状态轮询取结果。
func _web_writeback_start(role_id: String, allowed: PackedStringArray) -> Dictionary:
	var override := _pick_columns(role_id, allowed)
	if override.is_empty():
		var empty := _result(true, "该职业没有调试改动，未写入表格", {"changed": []})
		last_writeback = empty
		writeback_finished.emit(empty)
		return empty
	var bridge: Variant = _javascript_bridge()
	if bridge == null:
		return _web_fail("当前环境不支持浏览器选表")
	_web_pending_role = role_id
	_web_pending_columns = allowed
	_web_elapsed = 0.0
	bridge.call("eval", _WEB_PICK_SCRIPT)
	bridge.call("eval", "window.capytablePick()")
	_arm_web_poll()
	return {"ok": true, "pending": true, "message": "请在浏览器中选择角色表 CSV"}


## 轮询浏览器里的选择结果；结果文本由全局变量带回，避免跨语言回调。
func _poll_web_pick() -> void:
	var bridge: Variant = _javascript_bridge()
	if bridge == null or _web_pending_role.is_empty():
		return
	var state := String(bridge.call("eval", "(window.__capy && window.__capy.state) || ''"))
	if state == "picked":
		var text := String(bridge.call("eval", "window.__capy.text"))
		var name := String(bridge.call("eval", "window.__capy.name"))
		_on_web_file_loaded([text, name])
		return
	if state == "cancelled":
		_web_pending_role = ""
		_finish_web(_web_fail("未选择表格文件，未回填"))
		return
	_web_elapsed += WEB_POLL_SECONDS
	if _web_elapsed > WEB_POLL_LIMIT_SECONDS:
		_web_pending_role = ""
		_finish_web(_web_fail("等待选择表格超时，未回填"))
		return
	_arm_web_poll()


func _arm_web_poll() -> void:
	var loop := Engine.get_main_loop()
	if loop == null:
		return
	var timer: SceneTreeTimer = loop.create_timer(WEB_POLL_SECONDS)
	timer.timeout.connect(_poll_web_pick, CONNECT_ONE_SHOT)


## 浏览器读回文本后，在内存里回填并触发下载；不声称已写入磁盘。
func _on_web_file_loaded(args: Array) -> void:
	var text := String(args[0]) if args.size() > 0 else ""
	var name := String(args[1]) if args.size() > 1 else "role.csv"
	var role_id := _web_pending_role
	var allowed := _web_pending_columns
	_web_pending_role = ""
	_web_pending_columns = []
	if text.is_empty():
		_finish_web(_web_fail("未选择表格文件，未回填"))
		return
	var override := _pick_columns(role_id, allowed)
	var prepared := _prepare_text(text, role_id, override)
	if not bool(prepared.get("ok", false)):
		_finish_web(prepared)
		return
	var updated: String = prepared["text"]
	if updated == text:
		_finish_web(_result(true, "表格已是目标值，无需替换", {"changed": prepared["changed"]}))
		return
	var download_name := name if name.ends_with(".csv") else "role.csv"
	var bridge: Variant = _javascript_bridge()
	if bridge == null:
		_finish_web(_web_fail("当前浏览器不支持导出文件"))
		return
	bridge.call("eval", _WEB_DOWNLOAD_SCRIPT)
	bridge.call("eval", "window.capytableDownload(%s, %s)" % [JSON.stringify(download_name), JSON.stringify(updated)])
	_finish_web(_result(true, "已生成回填后的 %s，请下载后替换原表（浏览器不能直接写盘，未自动保存）" % download_name, {
		"changed": prepared["changed"],
		"exported": true,
	}))


func _finish_web(result: Dictionary) -> void:
	last_writeback = result
	writeback_finished.emit(result)


func _web_fail(message: String) -> Dictionary:
	var result := _result(false, message)
	last_writeback = result
	writeback_finished.emit(result)
	return result


## Web 专有单例只在浏览器构建存在，其他平台按不可用处理。
func _javascript_bridge() -> Variant:
	if not Engine.has_singleton("JavaScriptBridge"):
		return null
	return Engine.get_singleton("JavaScriptBridge")


const _WEB_PICK_SCRIPT := """
window.__capy = {state: 'idle', text: '', name: ''};
window.capytablePick = function() {
	var input = document.createElement('input');
	input.type = 'file';
	input.accept = '.csv,text/csv';
	input.style.position = 'fixed';
	input.style.left = '-1000px';
	document.body.appendChild(input);
	input.addEventListener('change', function() {
		var file = input.files && input.files[0];
		if (!file) { input.remove(); window.__capy.state = 'cancelled'; return; }
		var reader = new FileReader();
		reader.onload = function() {
			window.__capy = {state: 'picked', text: String(reader.result), name: file.name};
			input.remove();
		};
		reader.onerror = function() { window.__capy.state = 'cancelled'; input.remove(); };
		reader.readAsText(file, 'utf-8');
	});
	window.addEventListener('focus', function() {
		setTimeout(function() {
			if (window.__capy && window.__capy.state === 'idle') { window.__capy.state = 'cancelled'; }
		}, 1000);
	}, {once: true});
	input.click();
};
"""

const _WEB_DOWNLOAD_SCRIPT := """
window.capytableDownload = function(name, text) {
	var blob = new Blob([text], {type: 'text/csv;charset=utf-8'});
	var link = document.createElement('a');
	link.href = URL.createObjectURL(blob);
	link.download = name;
	document.body.appendChild(link);
	link.click();
	setTimeout(function() { URL.revokeObjectURL(link.href); link.remove(); }, 2000);
};
"""
