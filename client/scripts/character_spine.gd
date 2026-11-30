extends RefCounted
## 大厅与战斗共用骨架和图集，每次创建独立的节点、皮肤状态与动画轨道。

const ASSET := "res://assets/art/characters/party_spine/party"
# 骨架原点在脚底，约 900 源像素的站姿适配既有角色占位尺寸。
const SOURCE_HEIGHT := 900.0
const ATTACKS := {
	"warrior": "attack",
	"mage": "attack_mage",
	"priest": "attack_priest",
	"rogue": "attack_rogue",
}

static var _loaded := false
static var _data: Resource


## 按职业键设置独立实例的皮肤和初始姿势。返回空时由调用方保留原本体。
static func create(class_id: String) -> Node2D:
	if not ATTACKS.has(class_id):
		return null
	if not _loaded:
		_loaded = true
		_data = _load_data()
	if _data == null or _data.call("find_skin", class_id) == null or _data.call("find_animation", ATTACKS[class_id]) == null:
		return null
	var sprite := ClassDB.instantiate(&"SpineSprite") as Node2D
	if sprite == null:
		return null
	sprite.call("set_update_mode", ClassDB.class_get_integer_constant(&"SpineConstant", &"UpdateMode_Manual"))
	sprite.call("set_skeleton_data_res", _data)
	var skeleton: Object = sprite.call("get_skeleton")
	if skeleton == null or sprite.call("get_animation_state") == null:
		sprite.free()
		return null
	skeleton.call("set_skin_by_name", class_id)
	skeleton.call("set_to_setup_pose")
	return sprite


## 每次运行只尝试读一次共享资源。两页图集及公共动作必须齐备。
static func _load_data() -> Resource:
	if not ClassDB.class_exists(&"SpineSprite") or not ClassDB.class_exists(&"SpineSkeletonDataResource"):
		return null
	for suffix in [".atlas", ".spine-json", ".png", "_2.png"]:
		if not ResourceLoader.exists(ASSET + suffix):
			return null
	var atlas := ResourceLoader.load(ASSET + ".atlas")
	var skeleton_file := ResourceLoader.load(ASSET + ".spine-json")
	if atlas == null or skeleton_file == null:
		return null
	var textures: Array = atlas.call("get_textures")
	if textures.size() != 2 or textures.has(null):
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
