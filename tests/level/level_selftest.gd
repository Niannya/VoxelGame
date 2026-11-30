## 关卡模块自检：不依赖编辑器、不依赖美术、不开窗口。
##
## 跑法：
##   & "C:\Users\28257\Desktop\Godot_v4.6.2-stable_win64.exe" --headless `
##       --path "C:\Users\28257\Downloads\VoxelGame-main (2)\VoxelGame-main" `
##       res://tests/level/level_selftest.tscn
##
## 改完掉落表 / 挖掘结算 / 深度推进后**必须**跑一遍再提交，别人也靠它判断有没有被你的改动弄坏。
extends Node

var _failures: Array[String] = []


func _ready() -> void:
	_test_loot_table()
	_test_mining()
	_test_boundary()
	_test_depth()
	_test_cart_reasons()
	_test_spawner()
	_test_economy()
	_test_floor_and_rooms()
	_test_reclaim_and_pillar()
	_test_collapse_debris()
	await _test_sandbox_scene()

	if _failures.is_empty():
		print("LEVEL SELFTEST: PASS")
		get_tree().quit(0)
		return
	for f in _failures:
		printerr("FAIL: " + f)
	print("LEVEL SELFTEST: FAIL (%d)" % _failures.size())
	get_tree().quit(1)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


# ---------------------------------------------------------------- L01 掉落表

func _test_loot_table() -> void:
	var table := LevelLootDataL01.build()
	for problem in table.validate():
		_failures.append(problem)

	_expect(table.entries.size() == 18, "掉落表应有 18 件，实际 %d" % table.entries.size())
	_expect(table.total_weight(1) == 100000, "第 1 层权重合计应为 100000")
	_expect(table.total_weight(7) == 100000, "第 7 层权重合计应为 100000")
	_expect(table.total_weight(9) == table.total_weight(7), "第 9 层应沿用第 7 层")

	var ev1 := table.expected_value(1)
	var ev7 := table.expected_value(7)
	_expect(absf(ev1 - 8.455) < 0.02, "第 1 层每格期望 %.3f 偏离 8.455" % ev1)
	_expect(absf(ev7 - 9.061) < 0.02, "第 7 层每格期望 %.3f 偏离 9.061" % ev7)

	# 高价档随深度增长，西瓜皮让出
	var yongle: LevelLootEntry = null
	var watermelon: LevelLootEntry = null
	for e in table.entries:
		if e.item_id == &"antique_yongle":
			yongle = e
		elif e.item_id == &"junk_watermelon":
			watermelon = e
	_expect(yongle != null and yongle.weight_at(1) == 300 and yongle.weight_at(7) == 600,
		"《永乐大典》权重应为 300 → 600")
	_expect(watermelon != null and watermelon.weight_at(1) == 15400 and watermelon.weight_at(7) == 14800,
		"西瓜皮权重应为 15400 → 14800")

	# 抽样：垃圾类占比应接近 75.56%
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var samples := 20000
	var junk := 0
	for _i in samples:
		var entry := table.roll(1, rng)
		if entry != null and entry.tier == &"junk":
			junk += 1
	var share := float(junk) / float(samples)
	_expect(absf(share - 0.7556) < 0.01, "垃圾占比 %.3f 偏离 0.7556" % share)


# ---------------------------------------------------------------- 挖掘结算

func _test_mining() -> void:
	var grid := LevelVoxelGrid.new()
	grid.auto_generate = false
	add_child(grid)

	var cell := Vector3i(0, 0, 0)
	grid.set_cell(cell, &"stone_a", 1)
	var power := {&"stone": 0.4}

	var r1: Array = grid.apply_mining([cell], power, null)
	_expect(r1.size() == 1 and not r1[0]["destroyed"], "第一次挖掘不应破坏")
	_expect(absf(r1[0]["ratio"] - 0.4) < 0.001, "第一次进度应为 0.4，实际 %.3f" % r1[0]["ratio"])

	grid.apply_mining([cell], power, null)
	var r3: Array = grid.apply_mining([cell], power, null)
	_expect(r3.size() == 1 and r3[0]["destroyed"], "第三次挖掘应破坏")
	_expect(r3[0]["drops"].size() == 1, "破坏应产出 1 件基础掉落")
	_expect(not grid.has_block(cell), "破坏后格子应清空")

	# 已清空的格子再挖不产生掉落
	var again: Array = grid.apply_mining([cell], power, null)
	_expect(again.is_empty(), "空格再挖不应有结果")

	# 多格一挥：逐格独立结算
	var cell_a := Vector3i(1, 0, 0)
	var cell_b := Vector3i(2, 0, 0)
	grid.set_cell(cell_a, &"stone_a", 1)
	grid.set_cell(cell_b, &"stone_b", 1)
	var multi: Array = grid.apply_mining([cell_a, cell_b], {&"stone": 5.0}, null)
	_expect(multi.size() == 2, "多格挥击应返回 2 条结果")
	_expect(multi[0]["destroyed"] and multi[1]["destroyed"], "高倍率应破坏两格")

	grid.queue_free()


func _test_boundary() -> void:
	var grid := LevelVoxelGrid.new()
	grid.auto_generate = false
	add_child(grid)
	var cell := Vector3i(3, 0, 3)
	grid.set_cell(cell, &"bedrock", 1)
	grid.apply_mining([cell], {&"default": 9999.0}, null)
	_expect(grid.has_block(cell), "边界方块不应被破坏")
	grid.queue_free()


# ---------------------------------------------------------------- L02 深度

func _test_depth() -> void:
	var state := LevelState.new()
	add_child(state)
	_expect(state.depth == 1, "开局应在第 1 层")
	_expect(state.floor_length(1) == 50 and state.floor_length(3) == 150, "层长应为 50×d")
	_expect(state.descent_point(1) == 50 and state.descent_point(2) == 150,
		"下潜点应为 25×d×(d+1)")

	state.advance_to(state.route_origin_z - 49.0)
	_expect(state.progress == 49 and state.depth == 1, "49 格应仍在第 1 层")

	state.advance_to(state.route_origin_z - 50.0)
	_expect(state.progress == 50, "应累计到 50 格")
	_expect(state.depth == 2, "50 格应下潜到第 2 层")

	state.advance_to(10.0)
	_expect(state.progress == 50, "往回开不应增加里程")
	_expect(state.floor_progress() == 0, "刚下潜时本层进度应为 0")

	state.queue_free()


# ---------------------------------------------------------------- L04 停车原因

func _test_cart_reasons() -> void:
	var grid := LevelVoxelGrid.new()
	grid.auto_generate = false
	add_child(grid)

	# 用格心坐标放方块：一格 2×1×1 米，格 (0,0,0) 盖住原点附近
	grid.set_cell(Vector3i(0, 0, 0), &"stone_a", 1)

	var cart := LevelCartController.new()
	cart._grid = grid
	cart.require_track = false
	var reason: int = cart._check_ahead(Vector3(0, 0, 0))
	_expect(reason == LevelCartController.StopReason.ROCK,
		"前方有方块应报 ROCK，实际 %d" % reason)

	# 车身 6 米宽，格心距原点 2 米处仍会被扫到；挪到 20 米外才真的空
	reason = cart._check_ahead(Vector3(0, 0, -20))
	_expect(reason == LevelCartController.StopReason.NONE, "远处空场应可通行")

	grid.clear_cell(Vector3i(0, 0, 0))
	reason = cart._check_ahead(Vector3(0, 0, 0))
	_expect(reason == LevelCartController.StopReason.NONE, "清空后应可通行")

	cart.free()
	grid.queue_free()


# ---------------------------------------------------------------- L05 抽怪

func _test_spawner() -> void:
	for depth in [1, 2, 3, 5, 8]:
		var band := LevelMonsterSpawner.band_for(depth)
		var total := 0
		for key in band["weights"]:
			total += int(band["weights"][key])
		_expect(total == 100, "第 %d 层普通怪概率合计 %d，应为 100" % [depth, total])

	_expect(LevelMonsterSpawner.foreman_quota(3) == 6, "第 3 层保底工头应为 6 只")
	_expect(LevelMonsterSpawner.foreman_start_floor_progress(2) == 90,
		"第 2 层保底起点应为本层第 90 格")

	var rng := RandomNumberGenerator.new()
	rng.seed = 999
	var wanderer := 0
	var samples := 20000
	for _i in samples:
		if LevelMonsterSpawner.pick_normal(1, rng) == LevelMonsterSpawner.WANDERER:
			wanderer += 1
	var share := float(wanderer) / float(samples)
	_expect(absf(share - 0.70) < 0.02, "第 1 层游荡丧尸占比 %.3f 偏离 0.70" % share)


# ---------------------------------------------------------------- L06 经济

func _test_economy() -> void:
	var eco := LevelEconomyService.new()
	add_child(eco)
	_expect(eco.coins == 0, "开局共享金币应为 0")
	var earned := eco.sell([{"price": 10}, {"price": 16}])
	_expect(earned == 26 and eco.coins == 26, "卖 10+16 应得 26，实际 %d" % earned)
	_expect(not eco.try_spend(100), "余额不足不应扣钱")
	_expect(eco.coins == 26, "扣钱失败不应改余额")
	_expect(eco.try_spend(26) and eco.coins == 0, "足额扣钱后应归零")
	eco.queue_free()


# ---------------------------------------------------------------- L02 长矿道 + 房间

func _test_floor_and_rooms() -> void:
	var holder := Node3D.new()
	add_child(holder)
	var state := LevelState.new()
	state.name = "LevelState"
	holder.add_child(state)
	var grid := LevelVoxelGrid.new()
	grid.name = "Grid"
	holder.add_child(grid)   # _ready 会用默认生成器生成第 1 层

	# 第 1 层长度 = 50 格：z 从 6 一直到 -43
	_expect(grid.has_block(Vector3i(0, 0, -43)), "第 1 层应铺到 z=-43（50 格）")
	_expect(not grid.has_block(Vector3i(0, 0, -44)), "第 1 层不应超过 50 格")

	# 房间
	var rooms: Array = grid.rooms()
	_expect(rooms.size() == 2, "第 1 层应预留 2 个房间，实际 %d" % rooms.size())
	if rooms.is_empty():
		holder.queue_free()
		return

	var room: Dictionary = rooms[0]
	_expect(int(room["x_max"]) - int(room["x_min"]) + 1 == 9, "房间应为 9 格宽")
	var inside := Vector3i(int(room["x_min"]) + 1, 1, int(room["z_max"]))
	_expect(grid.has_block(inside), "房间内部应该填满矿")
	_expect(grid.room_id_at(inside) == StringName(room["id"]), "房间格应带 room_id")

	# 入口封死，挖开后才算显现
	var revealed := [0]
	grid.room_revealed.connect(func(_r: Dictionary) -> void: revealed[0] += 1)
	for i in range(int(room["x_min"]), int(room["x_max"]) + 1):
		for j in range(0, 3):
			grid.clear_cell(Vector3i(i, j, int(room["z_max"]) + 1))
	_expect(revealed[0] >= 1, "入口挖空后应发 room_revealed")

	holder.queue_free()


# ---------------------------------------------------------------- L03 拆轨产木 → 合成柱

func _test_reclaim_and_pillar() -> void:
	var holder := Node3D.new()
	add_child(holder)
	var grid := LevelVoxelGrid.new()
	grid.name = "Grid"
	grid.auto_generate = false
	holder.add_child(grid)

	var track := LevelTrackService.new()
	track.name = "Track"
	track.grid_path = NodePath("../Grid")
	track.build_delay = 0.0
	track.seed_initial_route = false
	holder.add_child(track)

	var pouch := LevelResourcePouch.new()
	holder.add_child(pouch)
	track.wood_gained.connect(pouch.add_wood)

	grid.set_cell(Vector3i(0, 0, 0), &"stone_a", 1)
	grid.apply_mining([Vector3i(0, 0, 0)], {&"default": 9.0}, null)
	_expect(track.track_count() == 1, "清岩后应铺 1 格轨道")

	# 拆 2 格轨道 = 4 根木头 = 1 根柱 + 1 根余料
	grid.set_cell(Vector3i(0, 0, -1), &"stone_a", 1)
	grid.apply_mining([Vector3i(0, 0, -1)], {&"default": 9.0}, null)
	track.reclaim(Vector3i(0, 0, 0))
	track.reclaim(Vector3i(0, 0, -1))
	_expect(pouch.wood == 1, "拆 2 格后应剩 1 根木头，实际 %d" % pouch.wood)
	_expect(pouch.pillars == 1, "3 木应自动合成 1 根柱，实际 %d" % pouch.pillars)
	_expect(pouch.take_pillar(), "应能取出成品柱")
	_expect(not pouch.take_pillar(), "柱子用完后不能再取")

	holder.queue_free()


# ---------------------------------------------------------------- L03 坍塌 → 落石挡路

func _test_collapse_debris() -> void:
	var holder := Node3D.new()
	add_child(holder)
	var grid := LevelVoxelGrid.new()
	grid.name = "Grid"
	grid.auto_generate = false
	holder.add_child(grid)

	var stability := LevelStabilityService.new()
	stability.name = "Stability"
	stability.grid_path = NodePath("../Grid")
	holder.add_child(stability)

	# 在 0 段清开一格 → 激活该段；然后强制跑到坍塌
	grid.set_cell(Vector3i(0, 0, 0), &"stone_a", 1)
	grid.apply_mining([Vector3i(0, 0, 0)], {&"default": 9.0}, null)
	_expect(stability.is_active(0), "清开主路格应激活 0 段")

	var collapsed := [0]
	stability.segment_collapsed.connect(func(_s: int) -> void: collapsed[0] += 1)
	stability._process(100.0)
	_expect(collapsed[0] == 1, "稳定度归零应发 segment_collapsed")

	# 坍塌应在通路里压出落石
	var debris := 0
	for c in grid.cell_positions():
		if grid.block_id_at(c) == &"debris":
			debris += 1
	_expect(debris > 0, "坍塌后应压出落石，实际 %d 格" % debris)

	# 矿车遇到落石应报 DEBRIS，而不是 ROCK
	var cart := LevelCartController.new()
	cart._grid = grid
	cart.require_track = false
	var reason: int = cart._check_ahead(Vector3(0, 0, 2))
	_expect(reason == LevelCartController.StopReason.DEBRIS,
		"落石挡路应报 DEBRIS，实际 %d" % reason)
	cart.free()

	holder.queue_free()


# ---------------------------------------------------------------- 装配体（冒烟）

## 把 level_sandbox.tscn 真的跑起来，检查"生成 → 铺轨 → 矿车被岩块挡住"这条链。
func _test_sandbox_scene() -> void:
	var packed: PackedScene = load("res://scenes/levels/level_sandbox.tscn")
	if packed == null:
		_failures.append("加载不到 level_sandbox.tscn")
		return
	var root: Node = packed.instantiate()
	add_child(root)

	for _i in 220:
		await get_tree().physics_frame

	var grid: LevelVoxelGrid = root.get_node_or_null("Grid")
	var cart: LevelCartController = root.get_node_or_null("MineCart")
	var track: LevelTrackService = root.get_node_or_null("Track")

	_expect(grid != null and grid.cell_count() > 0, "沙盒场景应生成矿洞格子")
	# 起始空腔长 16 格，矿体从 z=-10 开始
	_expect(grid.has_block(Vector3i(0, 0, -12)), "矿体段应该被填满")
	_expect(not grid.has_block(Vector3i(0, 0, -2)), "起始空腔里应该没有方块")
	_expect(grid.block_size() == Vector3(2, 1, 1), "一格应为 2×1×1 米，实际 %s" % grid.block_size())
	_expect(track != null and track.track_count() > 0, "开局应铺好起始段的旧轨")
	_expect(cart != null and cart.global_position.z < -1.0, "矿车应已经往前开（实际 %.2f）" % (cart.global_position.z if cart else 0.0))
	_expect(cart != null and cart.stop_reason == LevelCartController.StopReason.ROCK,
		"矿车应因岩块停下（实际 %d）" % (cart.stop_reason if cart else -1))

	root.queue_free()
