## L07 随机事件路由：只做"登记 + 判定入口 + 本局状态"，具体效果分发出去。
##
## 已实现：事件编号表、触发记录、本局状态容器（钱包/押运/借料/尸潮标记）。
## 未实现：16 项事件的判定条件与效果（见 Docs/Dev/关卡缺口清单.md）——
## 每接一个事件，在这里加一个 `_on_<id>()` 并在 `_evaluate()` 里挂上触发源。
##
## 给其他模块的约定：
## - 别的模块只调 `trigger(id, payload)` 上报"我这边发生了什么"，
##   由本节点决定要不要真的发事件；状态用 `set_state/get_state` 存。
## - 金币/天赋/掉落的实际结算不在这里，分别调 EconomyService / P09 / L01。
class_name LevelEventRouter
extends Node

signal event_triggered(event_id: int, payload: Dictionary)

## 事件编号 → 名称（保留原表编号，方便和策划案对照）。
const EVENT_NAMES := {
	1: "商人的报恩",
	2: "借两根枕木，下次还",
	4: "商人的货物押运",
	5: "熔炉厌食",
	6: "熔炉评上自助餐",
	7: "绳结说它累了",
	8: "全队突然走出了队形",
	9: "丧尸自觉排队",
	10: "丧尸医药箱写着“随便拿”",
	11: "手推补给车刹不住",
	12: "安全帽抽中模范员工",
	13: "商人把摊摆在轨道上",
	14: "方块吐出一张“全队请签收”",
	15: "熔炉点菜",
	16: "矿物房",
	18: "尸潮",
}

## 本局事件状态（钱包是否归还、押运进度、借料次数、尸潮是否已触发…）。
var _state: Dictionary = {}
## 每个事件本局触发过的次数（用于"每层最多一次""每个名额只触发一次"）。
var _fired: Dictionary = {}
## 尸潮每层只判一次。
var _horde_done: Dictionary = {}
## 尸潮概率（需求案 25%）。
@export var horde_chance: float = 0.25


func trigger(event_id: int, payload: Dictionary = {}) -> bool:
	if not EVENT_NAMES.has(event_id):
		push_warning("未知事件编号: %d" % event_id)
		return false
	_fired[event_id] = int(_fired.get(event_id, 0)) + 1
	event_triggered.emit(event_id, payload)
	return true


# ---------------------------------------------------------------- 具体判定（L05/L06 落地的部分）

## 尸潮（18）：第 2 层起、本层过半、还没进最后 10 格、且后方有连通出生点，25% 一次。
## 返回是否开启；同一层只判一次。
func try_horde(depth: int, floor_ratio: float, has_spawn_point: bool,
		rng: RandomNumberGenerator) -> bool:
	if depth < 2 or depth in _horde_done:
		return false
	if floor_ratio < 0.5 or floor_ratio >= 0.8:
		return false
	if not has_spawn_point:
		return false
	_horde_done[depth] = true
	if rng.randf() >= horde_chance:
		return false
	trigger(18, {"depth": depth})
	return true


## 幸运方块（11–14）：按当前条件筛候选，等概率抽一个。
## context 由调用方给：low_materials / colleague_down / market_nearby。
## 14「全队请签收」无条件可出，所以候选池永远不空。
func roll_lucky(context: Dictionary, rng: RandomNumberGenerator) -> int:
	var pool: Array = []
	if bool(context.get("low_materials", false)):
		pool.append(11)
	if bool(context.get("colleague_down", false)):
		pool.append(12)
	if bool(context.get("market_nearby", false)):
		pool.append(13)
	pool.append(14)

	var id: int = pool[rng.randi_range(0, pool.size() - 1)]
	trigger(id, context)
	return id


## 熔炉事件 → 5 厌食 / 6 自助餐 / 15 点菜。
func on_furnace_event(kind: StringName) -> void:
	match kind:
		&"anorexia":
			trigger(5)
		&"buffet":
			trigger(6)
		&"order":
			trigger(15, {"order": get_state("order_key", &"")})
		&"frenzy":
			trigger(15)   # 收购热潮是天赋，按同一入口记一次


## 挖开房间 → 16 矿物房；交付房走 4。
func on_room_revealed(room: Dictionary) -> void:
	trigger(16, {"room": room})


## 钱包事件（1）：归还 → 下次交易打折且好货概率提升；私吞 → 涨价、好货率下降。
func settle_wallet(returned: bool) -> void:
	set_state("wallet_returned", returned)
	if returned:
		trigger(1, {"choice": "return"})
	else:
		trigger(1, {"choice": "keep"})


## 下次相遇的成交价修正（1.0 = 原价）。
func next_merchant_price_multiplier() -> float:
	if get_state("wallet_returned", null) == null:
		return 1.0
	return 0.85 if bool(get_state("wallet_returned")) else 1.1


## 押运（4）：接单记下货物与价值，交付按实际价值的 2 倍结算。
func start_escort(value: int) -> void:
	set_state("escort_value", value)
	set_state("escort_active", true)
	trigger(4, {"phase": "accept", "value": value})


func deliver_escort(delivered_value: int) -> int:
	if not bool(get_state("escort_active", false)):
		return 0
	set_state("escort_active", false)
	var payout := delivered_value * 2
	trigger(4, {"phase": "deliver", "payout": payout})
	return payout


func fired_count(event_id: int) -> int:
	return int(_fired.get(event_id, 0))


func event_name(event_id: int) -> String:
	return String(EVENT_NAMES.get(event_id, "未知事件"))


func set_state(key: String, value: Variant) -> void:
	_state[key] = value


func get_state(key: String, fallback: Variant = null) -> Variant:
	return _state.get(key, fallback)


## 本局重开时清空。
func reset() -> void:
	_state.clear()
	_fired.clear()
