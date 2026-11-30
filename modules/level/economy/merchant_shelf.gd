## L06 商人货架：固定 2 件工具 + 2 件辅助道具 + 2 项天赋，按深度抽档次。
##
## 价格与效果来自需求案 L06 §二；货架在"遇到商人"时生成一次，全队共享，
## 每个商品位成交一次就售罄。这里只管"抽货架"，交易由 EconomyService 结算。
class_name LevelMerchantShelf
extends RefCounted

const CAT_TOOL := &"tool"
const CAT_SUPPLY := &"supply"
const CAT_TALENT := &"talent"

const TOOLS := [
	{"key": &"knife_fast", "name": "快手短刀", "tier": &"normal", "price": 70,
		"desc": "作用于前方 1 格，挥砍间隔缩短 20%"},
	{"key": &"pickaxe_long", "name": "加长矿刀", "tier": &"advanced", "price": 120,
		"desc": "作用于前方连续 2 格"},
	{"key": &"gun_reinforced", "name": "加固矿枪", "tier": &"normal", "price": 85,
		"desc": "射程 6 → 8 格，单路弹道"},
	{"key": &"gun_fast", "name": "快机匣矿枪", "tier": &"advanced", "price": 135,
		"desc": "每秒 3 轮射击"},
	{"key": &"hammer_heavy", "name": "重型工程锤", "tier": &"normal", "price": 75,
		"desc": "拆轨/搭柱时间缩短 20%"},
]

const SUPPLIES := [
	{"key": &"pillar", "name": "成品支撑柱", "tier": &"normal", "price": 18, "desc": "获得 1 根柱子"},
	{"key": &"medkit", "name": "急救包", "tier": &"normal", "price": 24, "desc": "恢复 2 点血"},
	{"key": &"armor", "name": "应急护具", "tier": &"normal", "price": 28, "desc": "抵消下一次接触扣血"},
	{"key": &"alarm", "name": "驱尸闹钟", "tier": &"advanced", "price": 42, "desc": "吸引附近普通丧尸 5 秒"},
	{"key": &"spray", "name": "喷雾药罐", "tier": &"advanced", "price": 46, "desc": "3×3 内每名清醒玩家回 1 点血"},
]

const TALENTS := [
	{"key": &"talent_area", "name": "范围挥镐", "tier": &"normal", "price": 30},
	{"key": &"talent_pierce", "name": "贯穿弹芯", "tier": &"normal", "price": 30},
	{"key": &"talent_long_blade", "name": "长刀", "tier": &"normal", "price": 30},
	{"key": &"talent_light_carry", "name": "轻装搬运", "tier": &"normal", "price": 30},
	{"key": &"talent_medic", "name": "矿工急救班", "tier": &"normal", "price": 30},
	{"key": &"talent_helmet", "name": "安全帽超常发挥", "tier": &"normal", "price": 30},
	{"key": &"talent_revive", "name": "起来，换班了", "tier": &"normal", "price": 30},
	{"key": &"talent_rope", "name": "绳子放个假", "tier": &"normal", "price": 30},
	{"key": &"talent_value_pick", "name": "值钱的那一镐", "tier": &"normal", "price": 42},
	{"key": &"talent_gun_speed", "name": "枪机踩油门", "tier": &"normal", "price": 42},
	{"key": &"talent_split", "name": "分裂枪口", "tier": &"normal", "price": 42},
	{"key": &"talent_frenzy", "name": "收购热潮", "tier": &"normal", "price": 42},
	{"key": &"talent_gold_rush", "name": "黄金大开采", "tier": &"advanced", "price": 60},
	{"key": &"talent_bomb", "name": "爆破弹药", "tier": &"advanced", "price": 60},
	{"key": &"talent_whirl", "name": "旋风收割", "tier": &"advanced", "price": 60},
	{"key": &"talent_lucky", "name": "鸿运当头", "tier": &"advanced", "price": 60},
]


## 每个商品位抽中高级档的概率（需求案 L06 §货架随深度刷新）。
static func advanced_chance(depth: int) -> float:
	match depth:
		1: return 0.10
		2: return 0.16
		3: return 0.22
		4: return 0.28
		5: return 0.34
		6: return 0.40
		_: return 0.45


## 生成一份货架：2 工具 + 2 辅助 + 2 天赋，同类不重复。
## 返回 [{category, tier, key, name, price, desc, sold}]
static func generate(depth: int, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	out.append_array(_pick(TOOLS, CAT_TOOL, 2, depth, rng))
	out.append_array(_pick(SUPPLIES, CAT_SUPPLY, 2, depth, rng))
	out.append_array(_pick(TALENTS, CAT_TALENT, 2, depth, rng))
	return out


static func _pick(pool: Array, category: StringName, count: int, depth: int,
		rng: RandomNumberGenerator) -> Array:
	var remaining: Array = pool.duplicate()
	var out: Array = []
	for _i in count:
		if remaining.is_empty():
			break
		var want_advanced := rng.randf() < advanced_chance(depth)
		var candidates: Array = []
		for item in remaining:
			var is_advanced: bool = item["tier"] == &"advanced"
			if is_advanced == want_advanced:
				candidates.append(item)
		if candidates.is_empty():
			candidates = remaining
		var picked: Dictionary = candidates[rng.randi_range(0, candidates.size() - 1)]
		remaining.erase(picked)
		var slot := picked.duplicate()
		slot["category"] = category
		slot["sold"] = false
		out.append(slot)
	return out
