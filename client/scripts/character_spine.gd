extends RefCounted
## 大厅与战斗共用骨架和图集，每次创建独立的节点、皮肤状态与动画轨道。

# 骨架原点在脚底，约 900 源像素的站姿适配既有角色占位尺寸。
const SOURCE_HEIGHT := 900.0
# 单次运行内，同一前缀只尝试加载一次；节点和皮肤状态仍按角色实例创建。
static var _data_by_path: Dictionary[String, Resource] = {}


## 按角色行建立独立皮肤和动画轨道。资源、皮肤或动作缺失时由调用方绘制占位。
static func create(spine: Dictionary) -> Node2D:
	var path := String(spine.get("asset_path", ""))
	var skin := String(spine.get("skin", ""))
	var attack := String(spine.get("attack_animation", ""))
	if path.is_empty() or skin.is_empty() or attack.is_empty():
		return null
	if not _data_by_path.has(path):
		_data_by_path[path] = _load_data(path)
	var data: Resource = _data_by_path[path]
	if data == null or data.call("find_skin", skin) == null or data.call("find_animation", attack) == null:
		return null
	var sprite := ClassDB.instantiate(&"SpineSprite") as Node2D
	if sprite == null:
		return null
	sprite.call("set_update_mode", ClassDB.class_get_integer_constant(&"SpineConstant", &"UpdateMode_Manual"))
	sprite.call("set_skeleton_data_res", data)
	var skeleton: Object = sprite.call("get_skeleton")
	if skeleton == null or sprite.call("get_animation_state") == null:
		sprite.free()
		return null
	skeleton.call("set_skin_by_name", skin)
	skeleton.call("set_to_setup_pose")
	return sprite


## 读取同前缀的骨架和图集；贴图名称及页数由图集决定，任一页缺失即回退。
static func _load_data(path: String) -> Resource:
	if not ClassDB.class_exists(&"SpineSprite") or not ClassDB.class_exists(&"SpineSkeletonDataResource"):
		return null
	if not ResourceLoader.exists(path + ".atlas") or not ResourceLoader.exists(path + ".spine-json"):
		return null
	var atlas := ResourceLoader.load(path + ".atlas")
	var skeleton_file := ResourceLoader.load(path + ".spine-json")
	if atlas == null or skeleton_file == null:
		return null
	var textures: Array = atlas.call("get_textures")
	if textures.is_empty() or textures.has(null):
		return null
	var data := ClassDB.instantiate(&"SpineSkeletonDataResource") as Resource
	data.call("set_atlas_res", atlas)
	data.call("set_skeleton_file_res", skeleton_file)
	if not data.call("is_skeleton_data_loaded"):
		return null
	for animation in ["idle", "walk", "run"]:
		if data.call("find_animation", animation) == null:
			return null
	return data
