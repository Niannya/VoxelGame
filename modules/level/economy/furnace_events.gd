## L06 熔炉事件：连投计数、加价/降价，以及"取最优惠"的结算顺序。
##
## 规则来自需求案 L06 §一：
##   厌食   30 秒内连投 8 件垃圾 → 接下来 15 秒垃圾 -20%；投 1 件矿物/古董可提前解除
##   自助餐 35 秒内连投 4 件售价 ≥16 → 下一件天然矿物 +25%
##   点菜   45 秒内连投 3 件售价 ≥24 → 点一种 10~24 的天然矿物，45 秒内首件 +30%
##   收购热潮（天赋触发）30 秒内前 5 件 +30%
## 单件同时命中多项时按 点菜 → 收购热潮 → 自助餐 取一项，只消耗实际用到的那项。
##
## 给其他模块的约定：投炉结算前调 `multiplier_for(item)` 拿倍数，卖出后调 `notify_sold(item)`。
class_name LevelFurnaceEvents
extends Node

signal event_triggered(kind: StringName)
signal event_cleared(kind: StringName)

## 窗口与阈值（首测值，改这里就能调平衡）。
@export var junk_window: float = 30.0
@export var junk_threshold: int = 8
@export var junk_window_seconds: float = 15.0
@export var buffet_window: float = 35.0
@export var buffet_threshold: int = 4
@export var order_window: float = 45.0
@export var order_threshold: int = 3
@export var order_duration: float = 45.0

const KIND_ANOREXIA := &"anorexia"
const KIND_BUFFET := &"buffet"
const KIND_ORDER := &"order"
const KIND_FRENZY := &"frenzy"

## 点菜候选（10~24 金币的天然矿物）。
const ORDER_CANDIDATES: Array[StringName] = [
	&"mineral_moonstone", &"mineral_gold", &"mineral_diamond",
]

var _time := 0.0
var _junk_times: Array = []
var _big16_times: Array = []
var _big24_times: Array = []

var _anorexia_left := 0.0
var _frenzy_left := 0.0
var _frenzy_uses := 0
var _order_key: StringName = &""
var _order_left := 0.0
var _buffet_pending := false

var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()


func _process(delta: float) -> void:
	_time += delta
	_prune()
	if _anorexia_left > 0.0:
		_anorexia_left = maxf(0.0, _anorexia_left - delta)
		if _anorexia_left <= 0.0:
			event_cleared.emit(KIND_ANOREXIA)
	if _frenzy_left > 0.0:
		_frenzy_left = maxf(0.0, _frenzy_left - delta)
		if _frenzy_left <= 0.0:
			_frenzy_uses = 0
	if _order_left > 0.0:
		_order_left = maxf(0.0, _order_left - delta)
		if _order_left <= 0.0:
			_order_key = &""
			event_cleared.emit(KIND_ORDER)


# ---------------------------------------------------------------- 查询

func is_anorexic() -> bool:
	return _anorexia_left > 0.0


func order_key() -> StringName:
	return _order_key


func frenzy_uses_left() -> int:
	return _frenzy_uses


## 这一件卖出时应乘的倍数（1.0 = 原价）。
func multiplier_for(item: Dictionary) -> float:
	var tier := StringName(item.get("tier", &"junk"))
	var mineral := bool(item.get("is_natural_mineral", false))
	var key := StringName(item.get("item_id", &""))

	# 优先：点菜 → 收购热潮 → 自助餐
	if _order_key != &"" and mineral and key == _order_key:
		return 1.3
	if _frenzy_uses > 0:
		return 1.3
	if _buffet_pending and mineral:
		return 1.25
	if tier == &"junk" and is_anorexic():
		return 0.8
	return 1.0


## 执行"这件用掉了哪个一次性效果"，避免同一效果被重复消耗。
func consume(item: Dictionary) -> void:
	var tier := StringName(item.get("tier", &"junk"))
	var mineral := bool(item.get("is_natural_mineral", false))
	var key := StringName(item.get("item_id", &""))

	if _order_key != &"" and mineral and key == _order_key:
		_order_key = &""
		_order_left = 0.0
		return
	if _frenzy_uses > 0:
		_frenzy_uses -= 1
		return
	if _buffet_pending and mineral:
		_buffet_pending = false
		return
	# 投一件矿物/古董可提前解除厌食
	if is_anorexic() and (tier == &"mineral" or tier == &"antique"):
		_anorexia_left = 0.0
		event_cleared.emit(KIND_ANOREXIA)


# ---------------------------------------------------------------- 计数

## 卖出/投入一件后记账。调用方应先 multiplier_for() 再 sell 再 notify_sold()。
func notify_sold(item: Dictionary) -> void:
	var tier := StringName(item.get("tier", &"junk"))
	var price := int(item.get("price", 0))

	if tier == &"junk":
		_junk_times.append(_time)
		if _junk_times.size() >= junk_threshold:
			_junk_times.clear()
			_anorexia_left = junk_window_seconds
			event_triggered.emit(KIND_ANOREXIA)
	if price >= 16:
		_big16_times.append(_time)
		if _big16_times.size() >= buffet_threshold:
			_big16_times.clear()
			_buffet_pending = true
			event_triggered.emit(KIND_BUFFET)
	if price >= 24:
		_big24_times.append(_time)
		if _big24_times.size() >= order_threshold:
			_big24_times.clear()
			_open_order()


func start_frenzy(uses: int = 5, seconds: float = 30.0) -> void:
	_frenzy_uses = uses
	_frenzy_left = seconds
	event_triggered.emit(KIND_FRENZY)


func _open_order() -> void:
	_order_key = ORDER_CANDIDATES[_rng.randi_range(0, ORDER_CANDIDATES.size() - 1)]
	_order_left = order_duration
	event_triggered.emit(KIND_ORDER)


func _prune() -> void:
	_junk_times = _prune_list(_junk_times, junk_window)
	_big16_times = _prune_list(_big16_times, buffet_window)
	_big24_times = _prune_list(_big24_times, order_window)


func _prune_list(times: Array, window: float) -> Array:
	var out: Array = []
	for t in times:
		if _time - float(t) <= window:
			out.append(t)
	return out
