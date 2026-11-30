## 沙盒专用控制器：给玩家上角色模型、补键位、并把手动拆轨/搭柱接上。
##
## 只给 `level_sandbox.tscn` 用；正式流程（game_flow）不需要它。
## 键位（首次运行自动注册，不写进 project.godot）：
##   P1  Q 拆枕木 / E 搭支撑柱
##   P2  小键盘 7 拆枕木 / 小键盘 9 搭支撑柱
class_name LevelSandboxControls
extends Node

@export var root_path: NodePath
@export var player_paths: Array[NodePath] = []
## 开局送多少木头（3 根 = 1 根柱，方便直接试搭柱）。
@export var starting_wood: int = 6
## 搭柱时相对矿车的位置（x 方向左右各一根）。
@export var pillar_offsets: Array[Vector3i] = [Vector3i(2, 0, -2), Vector3i(-2, 0, -2)]

var _root: LevelRoot
var _players: Array = []
var _last_message := ""


func _ready() -> void:
	_root = get_node_or_null(root_path) as LevelRoot
	for p in player_paths:
		var node := get_node_or_null(p)
		if node != null:
			_players.append(node)
	_assign_models()
	_ensure_actions()
	_bind_mouse_mine("p1_interact")
	if _root != null and _root.pouch != null and starting_wood > 0:
		_root.pouch.add_wood(starting_wood)


## 鼠标右键也当挖掘键（只给 P1；P2 继续用小键盘）。
## 正式流程要的话，把这段搬到 game_flow 或直接写进 project.godot 的输入映射。
func _bind_mouse_mine(action: String) -> void:
	if not InputMap.has_action(action):
		return
	for event in InputMap.action_get_events(action):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
			return
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_RIGHT
	InputMap.action_add_event(action, mouse)


## 给每个玩家装上角色选择表里的模型（沙盒没有选人界面，按下标顺延）。
func _assign_models() -> void:
	for i in _players.size():
		var player: Node = _players[i]
		if not player.has_method("set_character_model"):
			continue
		var index: int = i % CharacterRoster.count()
		var model := load(CharacterRoster.model_of(index)) as PackedScene
		player.set_character_model(model, 0)


## 注册沙盒键位（已存在就跳过）。
func _ensure_actions() -> void:
	var bindings := {
		"p1_reclaim": KEY_Q, "p1_pillar": KEY_E,
		"p2_reclaim": KEY_KP_7, "p2_pillar": KEY_KP_9,
	}
	for action in bindings:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		var event := InputEventKey.new()
		event.physical_keycode = bindings[action]
		InputMap.action_add_event(action, event)


func _process(_delta: float) -> void:
	if _root == null:
		return
	for i in _players.size():
		var player: Node = _players[i]
		var prefix: String = player.action_prefix
		if Input.is_action_just_pressed(prefix + "_reclaim"):
			reclaim_nearest()
		if Input.is_action_just_pressed(prefix + "_pillar"):
			place_pillar()


## 拆车尾后方最近的一格旧轨，产出 2 根木头。
func reclaim_nearest() -> bool:
	if _root == null or _root.cart == null:
		return false
	var cells: Array = _root.reclaimable_cells()
	if cells.is_empty():
		_last_message = "车尾后面还没有可拆的旧轨"
		return false
	var best: Variant = null
	var best_d := 1e9
	for cell in cells:
		var d: float = absf(float(cell.z) - _root.cart.global_position.z)
		if d < best_d:
			best_d = d
			best = cell
	var ok: bool = _root.reclaim_track(best)
	_last_message = "拆了一格旧轨，+2 木头" if ok else "拆轨失败"
	return ok


## 在矿车侧后方搭一根柱子（先从材料口袋扣）。
func place_pillar() -> bool:
	if _root == null or _root.cart == null:
		return false
	if _root.pouch == null or _root.pouch.pillars <= 0:
		_last_message = "没有成品柱了：先拆 3 根木头合成"
		return false
	var base := Vector3i(0, 0, int(round(_root.cart.global_position.z)))
	for offset in pillar_offsets:
		var cell := base + offset
		if _root.grid != null and _root.grid.has_block(cell):
			continue
		if _root.place_pillar(cell):
			_last_message = "搭了一根支撑柱"
			return true
	_last_message = "附近没有可搭柱的位置"
	return false


## 给 HUD/调试用的最近一条提示。
func last_message() -> String:
	return _last_message
