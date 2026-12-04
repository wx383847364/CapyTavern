extends RefCounted
## 大厅、战斗和预览共用整帧资源与播放接口，每个角色实例有独立轨道。

const SOURCE_HEIGHT := 900.0
const SEQUENCE_PATH := "res://assets/art/characters/%s_sequence/%s"
const REGISTERED_PAGES := {"warrior": 4, "rogue": 2, "mage": 3, "priest": 2}
# 战士沿用已验站姿，三职业整帧源缩小为旧显示基准的 3/4，保留原入场尺寸。
const SEQUENCE_BASE := {"rogue": 4.0 / 3.0, "mage": 4.0 / 3.0, "priest": 4.0 / 3.0}
# idle_000 按图集还原到 Spine 源坐标后量取帽／盔主体上缘，排除武器和装饰尖端。
const HEAD_TOP := {"warrior": -540.0, "rogue": -630.0, "mage": -600.0, "priest": -560.0}

# 失败也缓存，避免暂未到位的资源在每次进场时重复读取。
static var _data_by_path: Dictionary[String, Resource] = {}
static var _missing_actions: Dictionary[Array, bool] = {}


## 按职业配置建立独立皮肤和手动轨道。加载失败时记录原因，调用方继续绘制占位。
static func create(role: String, spine: Dictionary) -> Node2D:
	var path := String(spine.get("asset_path", ""))
	var skin := String(spine.get("skin", ""))
	if path.is_empty() or skin.is_empty():
		return _unavailable(role, path, "missing_config")
	# 配表误填旧路径时，在查询图集和骨架文件之前就截断。
	if not _is_sequence_path(role, path):
		return _unavailable(role, path, "sequence_path_required")
	if not _data_by_path.has(path):
		_data_by_path[path] = _load_data(role, path)
	var data: Resource = _data_by_path[path]
	if data == null:
		return _unavailable(role, path, "load_failed")
	if data.call("find_skin", skin) == null:
		return _unavailable(role, path, "missing_skin:" + skin)
	var sprite := ClassDB.instantiate(&"SpineSprite") as Node2D
	if sprite == null:
		return _unavailable(role, path, "sprite_unavailable")
	sprite.call("set_update_mode", ClassDB.class_get_integer_constant(&"SpineConstant", &"UpdateMode_Manual"))
	sprite.call("set_skeleton_data_res", data)
	var skeleton: Object = sprite.call("get_skeleton")
	if skeleton == null or sprite.call("get_animation_state") == null:
		sprite.free()
		return _unavailable(role, path, "state_unavailable")
	skeleton.call("set_skin_by_name", skin)
	skeleton.call("set_to_setup_pose")
	if SEQUENCE_BASE.has(role):
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	advance(sprite, 0.0)
	return sprite


## 在统一手动轨道上切换动作。整帧附件直接切到首帧，中间无插值。
static func play(sprite: Node2D, action: String, looped: bool) -> Object:
	var track: Object = sprite.call("get_animation_state").call("set_animation", action, looped, 0)
	if track != null:
		track.call("set_mix_duration", 0.0)
	return track


## 调用方决定时钟和倍率；零秒只把当前附件和朝向应用到画面。
static func advance(sprite: Node2D, seconds: float) -> void:
	sprite.call("update_skeleton", maxf(0.0, seconds))


## 调试进度条定位统一轨道，应用真实附件时不推进该轨道的播放时间。
static func seek(sprite: Node2D, track: Object, seconds: float) -> void:
	track.call("set_track_time", maxf(0.0, seconds))
	advance(sprite, 0.0)


## 单帧步进取当前整帧资源的时间轴关键帧，精度与调试台毫秒刻度相同。
static func frame_times_ms(sprite: Node2D, action: String) -> PackedInt32Array:
	var times := PackedInt32Array([0])
	var data: Resource = sprite.call("get_skeleton_data_res")
	var animation: Object = data.call("find_animation", action)
	if animation != null:
		for timeline: Object in animation.call("get_timelines"):
			if timeline == null:
				continue
			# 每条附件或序列记录的首项是起始秒数。取第一个到达关键帧的毫秒，
			# 并容许 Spine 浮点换算在整数毫秒处的极小误差。
			var stride := int(timeline.call("get_frame_entries"))
			var frames: PackedFloat32Array = timeline.call("get_frames")
			for index in range(0, frames.size(), stride):
				var ms := ceili(float(frames[index]) * 1000.0 - 0.001)
				if not times.has(ms):
					times.append(ms)
		var end := ceili(float(animation.call("get_duration")) * 1000.0 - 0.001)
		if not times.has(end):
			times.append(end)
	times.sort()
	return times


## 从当前职业的数据查询动作时长。请求未交付的动作只记一次，零表示跳过。
static func animation_duration(sprite: Node2D, role: String, path: String, action: String) -> float:
	var data: Resource = sprite.call("get_skeleton_data_res")
	var animation: Object = data.call("find_animation", action)
	if animation != null:
		var duration := float(animation.call("get_duration"))
		if is_finite(duration) and duration > 0.0:
			return duration
	var key := [role, action, path]
	if not _missing_actions.has(key):
		_missing_actions[key] = true
		push_warning("Spine action unavailable: role=%s action=%s resource=%s" % [role, action, path])
	return 0.0


## 两个场景使用各自的角色半径定尺，职业源单位换算和配置倍率在实例内共用。
static func display_scale(role: String, radius: float, spine: Dictionary) -> float:
	return radius * 2.0 / SOURCE_HEIGHT * float(SEQUENCE_BASE.get(role, 1.0)) * float(spine.get("scale", 1.0))


## 沿用场景占位，并把加载失败上下文留给验收日志。
static func _unavailable(role: String, path: String, reason: String) -> Node2D:
	push_warning("Spine resource unavailable: role=%s resource=%s reason=%s" % [role, path, reason])
	return null


## 共享的资源发现入口。调试角色列表只显示本职业整帧文件齐全的选项。
static func has_sequence_files(role: String, path: String) -> bool:
	return _is_sequence_path(role, path) and ResourceLoader.exists(path + ".atlas") and ResourceLoader.exists(path + ".spine-json")


## 正式职业只能引用自身批准的序列帧目录，旧共享骨架和跨职业路径一律拦截。
static func _is_sequence_path(role: String, path: String) -> bool:
	return REGISTERED_PAGES.has(role) and path == SEQUENCE_PATH % [role, role]


## 在缓存或创建角色前核对骨骼结构和动作轨道，防止旧资源改名替换。
static func _is_sequence_data(data: Resource) -> bool:
	if data.call("get_bones").size() != 1 or data.call("get_slots").size() != 1 or data.call("find_slot", "frame") == null:
		return false
	var animations: Array = data.call("get_animations")
	if animations.is_empty():
		return false
	for animation: Object in animations:
		var timelines: Array = animation.call("get_timelines")
		if timelines.is_empty():
			return false
		for timeline: Object in timelines:
			# 单根单槽也可能被加上旋转、平移或形变轨道，只允许整帧附件轨道。
			var type := String(timeline.call("get_type"))
			if type != "AttachmentTimeline" and type != "SequenceTimeline":
				return false
	return true


## 读取同前缀的整帧骨架与图集，校验页数和动作轨道后才登记。
static func _load_data(role: String, path: String) -> Resource:
	if not ClassDB.class_exists(&"SpineSprite") or not ClassDB.class_exists(&"SpineSkeletonDataResource"):
		return null
	if not has_sequence_files(role, path):
		return null
	var atlas := ResourceLoader.load(path + ".atlas")
	var skeleton_file := ResourceLoader.load(path + ".spine-json")
	if atlas == null or skeleton_file == null:
		return null
	var textures: Array = atlas.call("get_textures")
	if textures.has(null) or textures.size() != int(REGISTERED_PAGES[role]):
		return null
	var data := ClassDB.instantiate(&"SpineSkeletonDataResource") as Resource
	data.call("set_atlas_res", atlas)
	data.call("set_skeleton_file_res", skeleton_file)
	if not data.call("is_skeleton_data_loaded"):
		return null
	if not _is_sequence_data(data):
		push_warning("Spine sequence required: role=%s resource=%s" % [role, path])
		return null
	return data
