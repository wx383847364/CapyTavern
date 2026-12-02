extends RefCounted
## 大厅和战斗从同一职业行读取整帧资源，每个可见角色有自己的节点和动画轨道。

const SOURCE_HEIGHT := 900.0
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
	if not _data_by_path.has(path):
		_data_by_path[path] = _load_data(path, int(REGISTERED_PAGES.get(role, 0)))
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
	sprite.call("update_skeleton", 0.0)
	return sprite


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


## 读取同前缀骨架与图集。导入器可能略过坏页，四职业同时核对交付页数。
static func _load_data(path: String, expected_pages: int) -> Resource:
	if not ClassDB.class_exists(&"SpineSprite") or not ClassDB.class_exists(&"SpineSkeletonDataResource"):
		return null
	if not ResourceLoader.exists(path + ".atlas") or not ResourceLoader.exists(path + ".spine-json"):
		return null
	var atlas := ResourceLoader.load(path + ".atlas")
	var skeleton_file := ResourceLoader.load(path + ".spine-json")
	if atlas == null or skeleton_file == null:
		return null
	var textures: Array = atlas.call("get_textures")
	if textures.is_empty() or textures.has(null) or (expected_pages > 0 and textures.size() != expected_pages):
		return null
	var data := ClassDB.instantiate(&"SpineSkeletonDataResource") as Resource
	data.call("set_atlas_res", atlas)
	data.call("set_skeleton_file_res", skeleton_file)
	if not data.call("is_skeleton_data_loaded"):
		return null
	return data
