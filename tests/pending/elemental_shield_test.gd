extends SceneTree
## M3.6b 魔物元素盾（innate shield）验收测试 —— **待启用基线**
##
## 运行：
##   ... --headless --path . --script res://tests/pending/elemental_shield_test.gd
##   （或直接跑 run_tests.bat，PART 1.5 会把本文件报成 [PENDING] / [READY  ]）
##
## 规格：docs/implementation-tasks.md §42（重点 §42.3 系数表 / §42.4 结算顺序 /
##       §42.5 挤占 / §42.6 重生 / §42.9 测试计划）
## 施工：§42.13 九步，本文件对应第 8 步；第 1–7 步没做完之前它是红的，正常。
##
## 【为什么开头全是 has_method 门卫】
## 实测过：在 Godot 4.7 里调一个**不存在**的函数（哪怕用 Object.call 动态调用）
## 会抛 SCRIPT ERROR 并**直接中断 _initialize**，quit(0) 不执行 → 进程挂到超时，
## run_tests.bat 报 [HUNG] 而不是 [PENDING]。所以每一段都先探测方法在不在，
## 不在就记一条 [FAIL] 然后 return —— 这样红基线是「干净的失败」而不是「卡死」。
##
## 【八段对应 §42.9】
##   [1] 数据与基本谓词     [2] 盾在时全挡      [3] 反应削盾最快   [4] 系数差异
##   [5] 同属性打不破       [6] 3 回合重生      [7] 挤占规则       [8] 老契约不破

var failures: int = 0
var checks: int = 0
var table: ReactionTable

## 全绿时应执行 51 项；对不上 = 有测试段被静默跳过，所以这个数字本身也是一条断言。
const EXPECTED_CHECKS := 51

const SHIELD_U := 12.0          # 水法师盾量，§42.3
const MAGE_HP := 30


func _initialize() -> void:
	print("========== M3.6b 魔物元素盾测试 ==========")
	table = ReactionTable.new()
	table.load_from_file("res://data/tables/reactions.json")

	_test_data_and_predicates()
	_test_full_absorb()
	_test_reaction_breaks_fastest()
	_test_rate_table()
	_test_same_element_never_breaks()
	_test_regen_3_turns()
	_test_slot_eviction()
	_test_static_immunity_untouched()

	if checks != EXPECTED_CHECKS:
		printerr("  [FAIL] 覆盖不完整：本文件应执行 %d 项检查，实际 %d 项（有测试段被跳过 / 运行期脚本报错打断）" % [EXPECTED_CHECKS, checks])
		failures += 1

	print("---------------------------------------")
	print("共 %d 项检查，失败 %d 项" % [checks, failures])
	if failures == 0:
		print("PASS")
		quit(0)
	else:
		print("FAIL")
		quit(1)


# ---------------------------------------------------------------- 断言 / 造物

func _check(condition: bool, message: String) -> void:
	checks += 1
	if condition:
		print("  [ok]   %s" % message)
	else:
		failures += 1
		printerr("  [FAIL] %s" % message)


func _check_eq(actual, expected, message: String) -> void:
	_check(actual == expected, "%s（期望 %s，实际 %s）" % [message, str(expected), str(actual)])


## 浮点断言：用近似比较，避免 0.1+0.2 的尾巴把正确实现判红。
func _check_f(actual, expected: float, message: String) -> void:
	var ok := false
	if typeof(actual) == TYPE_INT or typeof(actual) == TYPE_FLOAT:
		ok = is_equal_approx(float(actual), expected)
	_check(ok, "%s（期望 %.2f，实际 %s）" % [message, expected, str(actual)])


## 方法没实现时统一记一条红并让该段提前退出（见文件头「为什么全是 has_method 门卫」）。
func _require(obj: Object, method: String, section: String) -> bool:
	if obj != null and obj.has_method(method):
		return true
	_check(false, "%s：%s 还没有 %s()（等第 %s 步实现）" % [section, obj.get_class() if obj != null else "null", method, _step_hint(method)])
	return false


func _step_hint(method: String) -> String:
	match method:
		"has_innate_shield", "get_innate_shield", "active_innate_shields":
			return "1"
		"shield_break_rate", "absorb_elemental_shield":
			return "3"
		"tick_innate_shield":
			return "5"
		_:
			return "?"


## 水法师：30hp / 5atk / 无静态免疫 / 12U 水盾（吸收量 24）。
## 注意：必须走 from_dict() 传 auras —— 手改数组的话 innate_template 是空的，[6] 永远测不过。
func _mage(owner: String = "") -> Unit:
	return Unit.from_dict({
		"id": "hydro_mage",
		"name": "水法师",
		"hp": MAGE_HP,
		"attack": 5,
		"owner": owner,
		"immunities": [],
		"auras": [
			{ "element": "water", "amount": SHIELD_U, "duration": 0, "innate": true },
		],
	})


func _battle_with(u: Unit) -> Battle:
	var b := Battle.new()
	var player := Unit.from_dict({ "id": "player", "name": "旅行者", "hp": 60 })
	var enemies: Array[Unit] = [u]
	b.setup(player, enemies, [], table, 20261130)
	b.first_move = "player"
	b.start_battle()
	b.board.place(u, "enemy_support", 1)
	return b


## 当前水盾的槽字典（没有盾 / 方法还没实现都返回 {}）。盾量取 amount。
## 这里也要先探测方法：get_innate_shield 没实现时直调同样会 SCRIPT ERROR 打断 _initialize。
func _shield(u: Unit) -> Dictionary:
	if u == null or not u.has_method("get_innate_shield"):
		return {}
	var slot = u.get_innate_shield(Element.WATER)
	if typeof(slot) != TYPE_DICTIONARY:
		return {}
	return slot


func _shield_amount(u: Unit) -> float:
	var slot := _shield(u)
	return float(slot.get("amount", NAN))


## 打一发元素盾，返回 { "absorbed": int, "hp_damage": int, "break_u": float, "broken": bool }。
func _hit(u: Unit, damage: int, element: String, reaction_type: String) -> Dictionary:
	return u.absorb_elemental_shield(damage, element, reaction_type)


# ---------------------------------------------------------------- [1] 数据与基本谓词

func _test_data_and_predicates() -> void:
	print("[1] 数据与基本谓词：盾不是免疫（本块的立身之本）")

	# 数据迁移（第 6 步）完成后才有水法师；先只断言「有 4 种敌人」。
	var enemies := DataLoader.load_enemies()
	_check_eq(enemies.size(), 4, "enemies.json 有 4 种敌人（含新增的水法师）")

	var u := _mage()
	_check_eq(u.auras.size(), 1, "水法师有 1 个附着槽")
	var slot: Dictionary = u.auras[0] if u.auras.size() > 0 else {}
	_check(str(slot.get("element", "")) == Element.WATER and float(slot.get("amount", 0.0)) == SHIELD_U,
		"这一槽是 12U 水（实际 element=%s amount=%s）" % [str(slot.get("element", "")), str(slot.get("amount", ""))])
	_check(bool(slot.get("innate", false)) == true, "from_dict 认出了 innate: true")

	var tmpl = u.get("innate_template")
	_check(typeof(tmpl) == TYPE_ARRAY and tmpl.size() == 1,
		"innate_template 存了 1 份盾的模板（实际 %s）" % str(tmpl))

	_check(u.immunities.is_empty(), "水法师的 immunities 是空的（盾不是免疫）")
	_check(u.is_immune(Element.WATER) == false, "is_immune(water) 是假 —— 盾绝不能走免疫短路")

	if not _require(u, "has_innate_shield", "[1]"):
		return
	_check(u.has_innate_shield(Element.WATER) == true, "has_innate_shield(water) 是真")
	_check(u.has_innate_shield(Element.FIRE) == false, "has_innate_shield(fire) 是假")


# ---------------------------------------------------------------- [2] 盾在时全挡

func _test_full_absorb() -> void:
	print("[2] 盾在时全挡：伤害进不了血，只削盾（数字照抄 §42.3 举例表）")
	var probe := _mage()
	if not _require(probe, "absorb_elemental_shield", "[2]"):
		return

	# 火（蒸发 amplify）× 6：吸收 6，不破血，破盾量 6/2×3.0 = 9.0，12 → 3
	var a := _mage()
	var r1 := _hit(a, 6, Element.FIRE, "amplify")
	_check_eq(int(r1.get("absorbed", -1)), 6, "火 6 伤害全部被吸收（absorbed = 6）")
	_check_eq(int(r1.get("hp_damage", -1)), 0, "火 6 伤害一点血都打不到（hp_damage = 0）")
	_check_f(r1.get("break_u", NAN), 9.0, "火蒸发的破盾量 = 6/2 × 3.0 = 9.0")
	_check_f(_shield_amount(a), 3.0, "盾量 12.00 → 3.00")

	# 雷（感电 coexist）× 6：k=0.5 → break 1.5 → 12 → 10.5
	var b := _mage()
	r1 = _hit(b, 6, Element.LIGHTNING, "coexist")
	_check_f(_shield_amount(b), 10.5, "雷感电打水盾：12.00 → 10.50（k = 0.5）")

	# 物理（element none）× 6：k=0.25 → break 0.75 → 12 → 11.25
	var c := _mage()
	r1 = _hit(c, 6, Element.NONE, "")
	_check_f(_shield_amount(c), 11.25, "物理打水盾：12.00 → 11.25（k = 0.25）")

	# 水（同元素、无反应）× 6：k=0.0 → 盾量一分不动、血也不掉
	var d := _mage()
	r1 = _hit(d, 6, Element.WATER, "")
	_check(float(r1.get("hp_damage", -1)) == 0.0 and _shield_amount(d) == SHIELD_U,
		"水打水盾：伤害 0、盾量仍 12.00（k = 0.0，同属性打不破）")


# ---------------------------------------------------------------- [3] 反应削盾最快

func _test_reaction_breaks_fastest() -> void:
	print("[3] 反应削盾最快：火打水盾两发破（12 → 3 → 破）")
	var probe := _mage()
	if not _require(probe, "absorb_elemental_shield", "[3]"):
		return
	if not _require(probe, "has_innate_shield", "[3]"):
		return

	var u := _mage()

	# 第一发：12 → 3
	_hit(u, 6, Element.FIRE, "amplify")
	_check_f(_shield_amount(u), 3.0, "第一发火之后盾量 = 3.00")
	_check(u.has_innate_shield(Element.WATER) == true, "第一发之后盾还在")

	# 第二发：3.00 只够吸 6 点（ceil(3×2)=6），破盾量 9.0 → 盾量 -6 → 破
	var r2 := _hit(u, 6, Element.FIRE, "amplify")
	_check(bool(r2.get("broken", false)) == true, "第二发火把盾打破（broken = true）")
	_check_eq(int(r2.get("hp_damage", -1)), 0, "第二发仍然全挡，hp_damage = 0")
	_check(u.has_innate_shield(Element.WATER) == false, "破盾后 has_innate_shield(water) 是假")
	_check(u.auras.is_empty(), "破盾后盾槽被移除（auras 为空）")

	# 第三发：没有盾了，正常掉血 6 点
	var r3 := _hit(u, 6, Element.FIRE, "")
	_check_eq(int(r3.get("hp_damage", -1)), 6, "第三发火没有盾挡，hp_damage = 6")
	u.take_damage(int(r3.get("hp_damage", 0)))
	_check_eq(u.hp, MAGE_HP - 6, "第三发之后血从 %d 掉到 %d" % [MAGE_HP, MAGE_HP - 6])


# ---------------------------------------------------------------- [4] 系数差异

func _test_rate_table() -> void:
	print("[4] 系数差异：同样是 6 点伤害，不同反应的削盾量按 §42.3 排开")
	var probe := _mage()
	if not _require(probe, "absorb_elemental_shield", "[4]"):
		return

	# 蒸发 amplify = 3.0 → 9.0
	var a := _mage()
	_check_f(_hit(a, 6, Element.FIRE, "amplify").get("break_u", NAN), 9.0, "amplify（蒸发/融化）k = 3.0 → break 9.0")

	# 超载 transformative = 2.0 → 6.0
	var b := _mage()
	_check_f(_hit(b, 6, Element.FIRE, "transformative").get("break_u", NAN), 6.0, "transformative（超载/超导/扩散）k = 2.0 → break 6.0")

	# 结晶 crystallize = 1.5 → 4.5
	var c := _mage()
	_check_f(_hit(c, 6, Element.GEO, "crystallize").get("break_u", NAN), 4.5, "crystallize（结晶）k = 1.5 → break 4.5")

	# 感电 coexist = 0.5 → 1.5（注意：必须在 type 之前先判 consume == 0，否则会走 2.0）
	var d := _mage()
	_check_f(_hit(d, 6, Element.LIGHTNING, "coexist").get("break_u", NAN), 1.5, "coexist（感电/冻结）k = 0.5 → break 1.5（没被当成 transformative 的 2.0）")

	# 物理 = 0.25 → 0.75
	var e := _mage()
	_check_f(_hit(e, 6, Element.NONE, "").get("break_u", NAN), 0.75, "物理 k = 0.25 → break 0.75")

	# 同元素、无反应 = 0.0 → 0
	var f := _mage()
	_check_f(_hit(f, 6, Element.WATER, "").get("break_u", NAN), 0.0, "同元素无反应 k = 0.0 → break 0.0")


# ---------------------------------------------------------------- [5] 同属性打不破

func _test_same_element_never_breaks() -> void:
	print("[5] 同属性打不破：水打水盾，磨 5 个完整回合也一分不掉")
	var probe := _mage()
	if not _require(probe, "absorb_elemental_shield", "[5]"):
		return

	var u := _mage("enemy")
	var b := _battle_with(u)

	# 这里必须跑完整回合结算，不能只连调 tick_auras()：
	# tick_auras 若没跳过 innate，duration:0 的盾第一回合就被删了 —— 只有完整回合才暴露。
	for i in range(5):
		var r := _hit(u, 6, Element.WATER, "")
		if i == 0:
			_check_eq(int(r.get("hp_damage", -1)), 0, "水打水盾：hp_damage = 0")
		b._settle_status("enemy")

	_check_f(_shield_amount(u), SHIELD_U, "连跑 5 个回合后盾量仍是 12.00")
	_check(u.has_innate_shield(Element.WATER) == true, "连跑 5 个回合后盾还在（tick_auras 跳过了 innate 槽）")


# ---------------------------------------------------------------- [6] 3 回合重生

func _test_regen_3_turns() -> void:
	print("[6] 破盾后第 3 回合重生 / 满盾不倒计时 / 槽满时重生优先")
	var probe := _mage()
	if not _require(probe, "tick_innate_shield", "[6]"):
		return
	if not _require(probe, "absorb_elemental_shield", "[6]"):
		return

	# --- 破盾后第 1、2 回合不回，第 3 回合回 ---
	var u := _mage("enemy")
	var b := _battle_with(u)
	_hit(u, 6, Element.FIRE, "amplify")
	_hit(u, 6, Element.FIRE, "amplify")
	_check(u.has_innate_shield(Element.WATER) == false, "先破盾（两发蒸发）")

	b._settle_status("enemy")
	_check(u.has_innate_shield(Element.WATER) == false, "破盾后第 1 回合结束：盾还没回来")
	b._settle_status("enemy")
	_check(u.has_innate_shield(Element.WATER) == false, "第 2 回合结束：盾还没回来")
	b._settle_status("enemy")
	_check(u.has_innate_shield(Element.WATER) == true, "第 3 回合结束：盾回来了（off-by-one 在这里暴露）")
	_check_f(_shield_amount(u), SHIELD_U, "重生后的盾量 == 模板值 12.00")

	# --- 满盾时不倒计时 ---
	var full := _mage("enemy")
	var b2 := _battle_with(full)
	for i in range(5):
		b2._settle_status("enemy")
	var timer = full.get("innate_timer")
	_check(typeof(timer) == TYPE_INT and int(timer) == 3,
		"满盾连跑 5 回合，innate_timer 恒等于 3（满盾不倒计时，实际 %s）" % str(timer))

	# --- 槽满时重生优先：普通附着要让位 ---
	var crowded := _mage("enemy")
	var b3 := _battle_with(crowded)
	_hit(crowded, 6, Element.FIRE, "amplify")
	_hit(crowded, 6, Element.FIRE, "amplify")
	_check(crowded.has_innate_shield(Element.WATER) == false, "槽满用例：先破盾")
	# 用 duration 长的普通附着把三槽占满（不然它们在重生之前自己就过期了）
	crowded.add_or_refresh_aura(Element.FIRE, 1.0, 9)
	crowded.add_or_refresh_aura(Element.ICE, 1.0, 9)
	crowded.add_or_refresh_aura(Element.LIGHTNING, 1.0, 9)
	_check_eq(crowded.auras.size(), 3, "槽满用例：普通附着占满 3 槽")
	b3._settle_status("enemy")
	b3._settle_status("enemy")
	b3._settle_status("enemy")
	_check(crowded.has_innate_shield(Element.WATER) == true and crowded.auras.size() <= 3,
		"槽满时重生优先：盾回来了且槽位没超额（实际 %d 槽）" % crowded.auras.size())


# ---------------------------------------------------------------- [7] 挤占规则

func _test_slot_eviction() -> void:
	print("[7] 挤占规则：只挤非 innate 的槽，盾不被普通附着挤掉")

	# 三槽全是 innate → 普通元素挂不上（盾优先），盾量也不许被合并改掉
	var tri := Unit.from_dict({
		"id": "tri", "name": "三盾木桩", "hp": 10,
		"auras": [
			{ "element": "water", "amount": 5.0, "duration": 0, "innate": true },
			{ "element": "fire", "amount": 5.0, "duration": 0, "innate": true },
			{ "element": "ice", "amount": 5.0, "duration": 0, "innate": true },
		],
	})
	tri.add_or_refresh_aura(Element.LIGHTNING, 1.0, 2)
	var water_amount := float(tri.get_aura(Element.WATER).get("amount", NAN))
	_check_eq(tri.auras.size(), 3, "三槽全 innate 时普通元素挂不上（仍是 3 槽）")
	_check(is_equal_approx(water_amount, 5.0),
		"放弃附着时盾量一点没动（水盾仍是 5.00，实际 %s）" % str(water_amount))

	# 同元素（水）再挂一次普通附着：不能和 innate 槽合并成普通槽
	var same := Unit.from_dict({
		"id": "same", "name": "水盾木桩", "hp": 10,
		"auras": [ { "element": "water", "amount": 8.0, "duration": 0, "innate": true } ],
	})
	same.add_or_refresh_aura(Element.WATER, 1.0, 2)
	_check(is_equal_approx(float(same.get_aura(Element.WATER).get("amount", 0.0)), 8.0),
		"同元素命中 innate 槽不走量相加，盾量仍是 8.00（盾没被变成普通附着）")

	# 有普通槽时：挤掉最旧的**普通**槽，盾不动
	var mix := Unit.from_dict({
		"id": "mix", "name": "混合木桩", "hp": 10,
		"auras": [
			{ "element": "water", "amount": 8.0, "duration": 0, "innate": true },
			{ "element": "fire", "amount": 1.0, "duration": 2 },
			{ "element": "ice", "amount": 1.0, "duration": 2 },
		],
	})
	mix.add_or_refresh_aura(Element.LIGHTNING, 1.0, 2)
	_check(mix.get_aura(Element.FIRE).is_empty() and is_equal_approx(float(mix.get_aura(Element.WATER).get("amount", 0.0)), 8.0),
		"满槽新挂雷：挤掉最旧的普通槽（火），盾（水 8.00）不动")
	var light := mix.get_aura(Element.LIGHTNING)
	_check(bool(light.get("innate", true)) == false, "新加的普通槽显式写了 innate = false")


# ---------------------------------------------------------------- [8] 老契约不破

func _test_static_immunity_untouched() -> void:
	print("[8] 老契约不破：静态免疫仍是「伤害 0 + 不反应 + 不挂槽」")
	var fire_slime := Unit.from_dict({
		"id": "fire_slime", "name": "火史莱姆", "hp": 20, "attack": 4,
		"immunities": ["fire"],
	})
	var golem := Unit.from_dict({
		"id": "golem", "name": "岩傀儡", "hp": 40, "attack": 6,
		"immunities": ["geo"],
	})

	_check(fire_slime.is_immune(Element.FIRE) == true, "火史莱姆仍然静态免疫火（is_immune 语义没被盾污染）")

	var r := Damage.compute(10, Element.FIRE, fire_slime, table)
	_check_eq(int(r["damage"]), 0, "火史莱姆受火伤害为 0")
	_check_eq(str(r["reaction"]), "", "火史莱姆受火攻击不触发反应（反应槽 -1）")

	var r2 := Damage.compute(10, Element.GEO, golem, table)
	_check(int(r2["damage"]) == 0 and fire_slime.get_aura(Element.FIRE).is_empty(),
		"岩傀儡受岩伤害为 0；静态免疫不会留下附着槽")
