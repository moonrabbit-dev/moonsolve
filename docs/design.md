# moonsolve 设计文档

> MoonBit 的 PubGrub 依赖版本求解器：不光给出能装的版本组合，
> 无解时还能用人话说清「谁跟谁冲突、为什么无解」。

## 1. 问题

依赖版本求解是每个包管理器都躲不开的核心问题：给定一组包、每个包的
可用版本、以及版本之间的依赖约束，求出一组彼此兼容的版本选择；
若不存在这样的组合，要能解释冲突来自哪里。

MoonBit 目前的状况是：

- **官方工具链 `moon` 的依赖解析是 Go 式 MVS（Minimal Version
  Selection，最小版本选择）**：沿依赖图取每包被要求版本中的最小者。
  MVS 简单、快速、可预测，但它不做真正的约束求解：不支持同一包的
  版本范围交集冲突检测，不会回溯尝试其他版本组合，也无法在无解时
  给出结构化的冲突解释。
- **生态里现有的 requirements 解析器只解析约束字符串、不做求解**
  （其 README 自注 "No version solver yet"）。也就是说，MoonBit
  生态目前没有一个可独立复用的版本求解器库：工具作者想做
  「为什么装不上」「换哪个版本能解」这类功能时无从下手。

moonsolve 要补的就是这一块：一个纯 MoonBit 实现、可嵌入任何工具的
PubGrub 求解器库。

## 2. 方案：PubGrub 算法

PubGrub 是 Dart 的 pub 包管理器提出、后被 uv（Python）等工具采用的
版本求解算法。它本质上是带冲突学习的 CDCL 式求解，核心概念：

- **Term（项）**：对一个包的版本集合的一个断言，分正项
  （「foo 的版本 ∈ 集合 S」）与负项（「foo 的版本 ∉ 集合 S」）。
  Term 是求解器内部统一的约束表达，`range` 包的区间集合就是
  Term 里版本集合的表示。
- **Incompatibility（不兼容集）**：一组不能同时成立的 Term，
  例如「foo 1.0 依赖 bar ^2.0」等价于不兼容集
  { foo=1.0, bar∉^2.0 }。依赖关系、无可用版本、根需求都统一
  翻译成不兼容集，求解过程就是不断用不兼容集做推导。
- **PartialSolution（部分解）**：求解过程中的状态，记录每个包
  已确定的版本（decision）与被推导出的版本范围收紧（derivation），
  每条 derivation 都挂着导致它的不兼容集——这是生成解释的原材料。
- **冲突推导（conflict resolution）**：当一个不兼容集的全部 Term
  都被当前部分解满足时产生冲突；求解器沿推导链回溯，合并出新的
  不兼容集（学到的约束），回跳到合适的决策层继续尝试。学到的
  不兼容集避免重复踩同一类冲突。
- **Derivation Tree（推导树）与人话解释**：无解时，最终冲突的
  不兼容集可以展开成一棵推导树；`report` 包把这棵树渲染成
  分步骤的自然语言解释，例如：

  ```
  Because foo 1.0.0 depends on bar ^2.0.0,
  and no versions of bar match ^2.0.0,
  foo 1.0.0 is forbidden.
  Because the root depends on foo ^1.0.0,
  version solving failed.
  ```

  这是 PubGrub 相对 MVS 与朴素回溯最有辨识度的能力，也是
  moonsolve 的主打卖点。

求解主循环：单元传播（unit propagation，用不兼容集收紧部分解）
→ 冲突则推导学习并回跳 → 无冲突则对下一个未定包做决策（选版本）
→ 全部包定版即 SAT，根不兼容集被推出即 UNSAT。

## 3. 模块划分

五个包，依赖方向自底向上（version ← range ← registry ← solver，
report 消费 solver 的推导树）：

| 包 | 职责 |
|---|---|
| `version` | SemVer 版本号的解析、比较与显示，是全项目的值类型地基。 |
| `range` | 版本区间集合（约束）的表示、运算与约束字符串解析，为 Term 提供版本集合。 |
| `registry` | 包注册表抽象：包名 → 版本列表 → 每版本的依赖清单，与数据源（内存/mock/mooncakes 索引）解耦。 |
| `solver` | PubGrub 求解主循环：不兼容集管理、单元传播、冲突推导与学习、决策与回跳，输出解或推导树。 |
| `report` | 把推导树渲染成分步推导文本（人话冲突解释）；SAT 时输出版本清单。v1 只做文本输出，面向工具的结构化（JSON）输出在 v2 路线图中，未实现。 |

此外，`cmd/main` 是命令行示例入口（内置两个示例场景），不属于库包。

**range 包的 prerelease 规则（v1，刻意从简）**：所有版本比较一律按
SemVer 先后顺序直接比较，不做 npm 式的 prerelease 特殊门控。两个
直接后果，都是有意为之并写进了测试：`>=1.0.0` 不包含 `1.0.0-alpha`
（它排在 1.0.0 之前）；`^1.2.3` 包含落在 [1.2.3, 2.0.0) 内的
`1.5.0-beta`。npm 式门控留待 v2 视真实需求再议。

## 4. 验证策略

求解器的正确性不能靠「看起来对」。本项目用三层验证：

1. **暴力对拍属性测试（核心防线）**：随机生成小注册表（少量包、
   每包少量版本、随机依赖），同一题同时喂给求解器与一个暴力
   枚举器（枚举全部版本组合逐一验约束）。断言两者结论一致：
   - 求解器报 **SAT** ⇒ 暴力必能找到解，且求解器给出的解本身
     必须通过约束校验；
   - 求解器报 **UNSAT** ⇒ 暴力必无解。
   随机种子固定可复现，失败时打印出完整注册表以便定位。
2. **经典场景回归集**：移植 pubgrub-rs 测试集中的经典场景
   （钻石依赖、冲突回溯、循环依赖、根冲突等）为固定用例，
   断言 SAT/UNSAT 结论与关键解释文本。
3. **回归测试纪律**：开发中每修掉一个 bug，先把触发它的最小
   注册表固化成一个命名测试再修，保证同一 bug 不复活。
   基础包（version/range）另有常规单元测试覆盖规范边界
   （如 semver.org 官方 prerelease 比较链）。

## 5. 评分证据计划（对照黑客松四项评分，各 25 分）

| 评分项 | 证据计划 |
|---|---|
| 工程深度 | PubGrub 核心算法实现（传播/学习/回跳/推导树）而非朴素回溯，简化项已在「实现进展」末尾明列；design.md 记录算法取舍；公开 API 面见各包的 `pkg.generated.mbti`（由 `moon info` 生成，接口摘要见附录）。 |
| 技术贡献 | 推导树 → 分步推导文本的渲染管线；随机注册表生成器 + 暴力枚举 oracle（位于 `solver` 测试代码中）构成一套求解器差分测试方法，可随测试命令直接复跑（见附录）。 |
| 生态增量 | MoonBit 首个版本求解器库（现有生态只有解析、无求解）；源码已公开于 GitHub，发布 mooncakes 在本赛季后续计划中（尚未发布）；为 `moon` 工具链提供 MVS 之外的求解/解释能力参考实现。 |
| 开发与验证 | 暴力对拍属性测试 + pubgrub-rs 场景移植 + bug 回归固化，三层验证全程留痕；提交历史按包/功能小步推进，每步 `moon test` 全绿才提交。 |

## 6. 范围切割

**v1（本赛季）**：

- version / range 基础包（已完成，见提交历史）；range 约束语法含
  `^`、`~`、比较符、逗号 AND、`||` OR、x-range、精确版本（均已实现）；
- registry 内存实现；
- solver 核心：传播、冲突推导与学习、决策、回跳；
- report：推导树文本解释；
- CLI 示例（已完成）：示例注册表写死在 `cmd/main` 里（菱形依赖与
  版本冲突两个场景），输出解或冲突解释；
- 三层验证（已齐备，证据见附录）；
- 剩余事项：发布 mooncakes（0.1.0）并提交验收。

**v2（后续）**：

- mooncakes 索引适配：直接以真实 MoonBit 生态注册表为数据源；
- 与 `moon` 工具的集成探索（如「为什么装不上」的解释子命令原型）；
- 更丰富的约束语法（npm 式 prerelease 门控等；x-range 已在 v1 实现）；
- report 的结构化（JSON）输出，供工具直接消费推导结果。

## 实现进展

**第一阶段（已完成）**：version 包（SemVer 解析/比较/显示）、range 包（区间集合的并/交/补 + npm 风格约束解析）。16 个测试全绿。

**第二阶段（已完成，2026-11-29）**：

- `registry` 包：内存注册表（`PackageVersion` / `Registry`），版本按升序保存、同名同版本重加替换依赖；5 个测试。
- `solver` 包：PubGrub 核心——Term/Incompatibility（含 Root / NoVersions / Dependency / Derived 四种 cause）、PartialSolution 累积交集、unit propagation、按官方算法的 conflict resolution（satisfier / previousSatisfier + 广义归结）与回跳、NoVersions 在决策时生成、合成根包 `$root`。决策启发式：候选最少优先（同数按包名）、选最高候选版本。
- `report` 包：把 `SolveError` 推导图自底向上渲染成 PubGrub 风格多行英文解释（叶子行来自 Dependency / NoVersions 事实、Derived 行引用两个父结论），SAT 时输出按包名排序的版本清单；3 个测试。

**验证（对拍）**：独立的暴力回溯求解器只存在于测试代码中，与主求解器在固定种子（自实现 LCG）随机小注册表上对拍：包数 2–4、每包 1–3 个版本、每版本 0–2 条随机依赖、范围模板含 ^/~/比较符/精确/区间。提交版测试含 **300 个随机用例，全部一致**（solver 说 SAT 则解通过全约束校验且满足极简性，UNSAT 则暴力无解）；另做过一次性 1000 例压力跑，同样全一致（SAT 382 / UNSAT 618）。全仓共 **35 个测试全绿**（16 + 5 + 11 + 3，其中 solver 含 10 个场景/回归测试 + 1 个对拍属性测试）。

对拍在第 184 例抓到一个真实 bug 并已修复、固化为回归测试：最初 Term 关系按「表示集合」的纯集合代数实现，但 PubGrub 的 Term 代数是极性感知的（负项允许包未被选中：负项永不是正项的子集、两个负项永不矛盾），混合极性的 union/subset/relation 必须按 pubgrub-rs 的 `Term` 语义分情况处理；纯集合版会在带环回依赖的注册表上误报 SAT。

**与完整 PubGrub 的差距（有意的简化）**：依赖不兼容按「每个版本一条」生成，未做相邻版本范围合并（正确性不受影响，推导图更长）；传播每轮全量重扫不兼容集合，未做 watched-term 增量索引；冲突学习把每个中间 prior cause 都登记为独立 Derived 不兼容（推导图更真实但更长）；决策层级计入根决策。因此本文对实现的一贯表述是「PubGrub 核心算法实现（含上述简化）」，不声称与 pubgrub-rs 逐项等价。

## 附录：验证证据与公开 API 摘要

以下输出与清单均为仓库当前状态的实测记录，可按所给命令复现。

**`moon test` 原始输出**（2026-11-29 实测，全仓汇总行）：

```text
$ moon test
Total tests: 35, passed: 35, failed: 0.
```

分包计数：`version` 6 + `range` 10 + `registry` 5 + `solver` 11
（场景/回归 10 + 对拍属性 1）+ `report` 3 = 35。

**关键测试清单**（文件名 + 代表性测试名）：

| 文件 | 代表性测试 |
|---|---|
| `version/version_test.mbt` | `semver.org precedence chain` |
| `range/range_test.mbt` | `caret range bounds`、`exact and x-ranges`、`prerelease follows plain SemVer order (documented v1 rule)` |
| `registry/registry_test.mbt` | `versions are kept sorted ascending regardless of insertion order` |
| `solver/solver_test.mbt` | `diamond dependency: ranges from both parents are intersected`、`backtracking: newest version with an unsatisfiable dependency falls back`、`regression case 184: cyclic back-dependency makes every root version fail` |
| `solver/brute_force_test.mbt` | `property: solver agrees with brute force on random registries` |
| `report/report_test.mbt` | `failure explanation names the conflicting packages and versions` |

**暴力对拍复现命令**：对拍即上表最后一个 solver 测试，随全仓测试
一同运行，无需额外步骤：

```sh
moon test
```

其实现在 `solver/brute_force_test.mbt`：固定 `let cases = 300`，
每例种子由用例下标派生（`(i + 1) * 1000003 + 17`，Knuth MMIX
常数 LCG），失败时打印完整注册表，故任何失败都可逐字复现。
正文中提到的 1000 例压力跑是开发期间的一次性运行，未固化为
提交版测试，不作为常规证据。

**case 184 回归测试**：`solver/solver_test.mbt` 中的
`regression case 184: cyclic back-dependency makes every root version fail`，
固化的是对拍第 184 例抓到的极性代数 bug 的最小注册表。

**关键解释文本断言**（`report/report_test.mbt` 节选，证明解释
管线有文本级断言、非仅断言 SAT/UNSAT）：

```moonbit
let text = @report.explain_failure(err)
assert_true(contains(text, "a 1.0.0 depends on c"))
assert_true(contains(text, "b 1.0.0 depends on c"))
assert_true(contains(text, "are incompatible"))
assert_true(contains(text, "version solving failed"))
```

**公开 API 摘要**（完整定义见各包 `pkg.generated.mbti`）：

- `solver`：`solve(Registry, String, Range) -> Result[Map[String, Version], SolveError]`；
- `report`：`explain_failure(SolveError) -> String`、`describe_solution(Map[String, Version]) -> String`；
- `registry`：`Registry::new / add / versions_of / dependencies_of`、`PackageVersion::new`；
- `range`：`Range::parse / contains / intersect / union / complement / is_subset`；
- `version`：`Version::parse / compare / to_string`。
