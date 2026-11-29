# moonsolve

**MoonBit 的 PubGrub 依赖版本求解器**：不光给出能装的版本组合，
无解时还能用人话说清「谁跟谁冲突、为什么无解」。

## 动机

依赖版本求解是每个包管理器都躲不开的核心问题。MoonBit 目前缺这一块：

- 官方工具链 `moon` 的依赖解析是 Go 式 **MVS（最小版本选择）**：
  简单快速，但不做真正的约束求解——不会在版本范围冲突时回溯尝试
  其他组合，也无法在无解时给出结构化的冲突解释；
- 生态里现有的 requirements 解析器只解析约束字符串、不做求解
  （其 README 自注 **"No version solver yet"**）。

moonsolve 用 **PubGrub 算法**（Dart pub 提出、uv 等工具采用的
带冲突学习的版本求解算法）补上这个空白，做成一个纯 MoonBit、
可嵌入任何工具的库：工具作者可以拿它做「为什么装不上」
「换哪个版本能解」这类 MVS 做不了的功能。

## 功能

- **真正的约束求解**：版本范围交集、冲突回溯、冲突学习与回跳
  （PubGrub 单元传播 + 冲突推导），不是朴素试错；
- **人话冲突解释**：无解时把冲突推导图渲染成 PubGrub 风格的
  分步英文解释——哪条依赖引入冲突、哪一步推出「此路不通」，一步步
  讲清，而不是只报一句 `version solving failed`；
- **npm 风格约束语法**：`^`、`~`、比较符、逗号 AND、`||` OR、
  x-range、精确版本，底层是规范化的版本区间集合（并/交/补/子集）；
- **SemVer 完整规则**：版本号解析与比较严格按 semver.org 规范
  （含 prerelease 比较链）；
- **数据源解耦**：注册表是抽象接口，v1 提供内存实现，
  换数据源不改求解器。

## 快速开始

需要 [MoonBit 工具链](https://www.moonbitlang.com/download)。

跑全部测试（当前 35 个，全绿）：

```sh
moon test
```

跑命令行示例（示例注册表写在 `cmd/main` 里，求解与解释都是
真实库代码的输出）：

```sh
moon run cmd/main            # 场景 A：可解的菱形依赖
moon run cmd/main conflict   # 场景 B：版本冲突 + 人话解释
moon run cmd/main all        # 两个场景都跑
```

场景 A 的输出：

```text
== Scenario A: diamond dependency (solvable) ==
app 1.0.0 depends on http ^1.0.0 and json ^1.0.0.
http 1.1.0 depends on text ^1.2.0; json 1.2.0 depends on text ^1.1.0.
text is available as 1.0.0, 1.2.0, 1.5.0 and 2.0.0.

Solving succeeded. Selected versions:
app 1.0.0
http 1.1.0
json 1.2.0
text 1.5.0
```

场景 B 的输出（全文，解释共 13 行推导）：

```text
== Scenario B: version conflict (unsolvable) ==
app 1.0.0 depends on web ^1.0.0 and api ^1.0.0.
web 1.0.0 depends on lib ^2.0.0; api 1.0.0 depends on lib ^1.0.0.
lib is available as 1.0.0 and 2.0.0.

Solving failed. Explanation:
The root project depends on app 1.0.0.
app 1.0.0 depends on web >=1.0.0 <2.0.0.
No versions of api match >1.0.0 <2.0.0.
api 1.0.0 depends on lib >=1.0.0 <2.0.0.
Because no versions of api match >1.0.0 <2.0.0 and api 1.0.0 depends on lib >=1.0.0 <2.0.0, api >=1.0.0 <2.0.0 and not lib >=1.0.0 <2.0.0 are incompatible.
web 1.0.0 depends on lib >=2.0.0 <3.0.0.
Because api >=1.0.0 <2.0.0 and not lib >=1.0.0 <2.0.0 are incompatible and web 1.0.0 depends on lib >=2.0.0 <3.0.0, api >=1.0.0 <2.0.0 and web 1.0.0 are incompatible.
No versions of web match >1.0.0 <2.0.0.
Because api >=1.0.0 <2.0.0 and web 1.0.0 are incompatible and no versions of web match >1.0.0 <2.0.0, api >=1.0.0 <2.0.0 and web >=1.0.0 <2.0.0 are incompatible.
app 1.0.0 depends on api >=1.0.0 <2.0.0.
Because api >=1.0.0 <2.0.0 and web >=1.0.0 <2.0.0 are incompatible and app 1.0.0 depends on api >=1.0.0 <2.0.0, app 1.0.0 and web >=1.0.0 <2.0.0 are incompatible.
Because app 1.0.0 depends on web >=1.0.0 <2.0.0 and app 1.0.0 and web >=1.0.0 <2.0.0 are incompatible, app 1.0.0 is forbidden.
Because the root project depends on app 1.0.0 and app 1.0.0 is forbidden, version solving failed.
```

## 作为库使用

当前状态：源码已公开于 GitHub，**mooncakes 尚未发布**（0.1.0 待
发布）。发布后，在你的模块 `moon.mod` 中声明依赖：

```moonbit
import {
  "moonrabbit-dev/moonsolve@0.1.0",
}
```

或运行 `moon add moonrabbit-dev/moonsolve@0.1.0`。在需要用到的
包的 `moon.pkg` 里导入子包：

```moonbit
import {
  "moonrabbit-dev/moonsolve/range",
  "moonrabbit-dev/moonsolve/registry",
  "moonrabbit-dev/moonsolve/report",
  "moonrabbit-dev/moonsolve/solver",
  "moonrabbit-dev/moonsolve/version",
}
```

调用方式（片段与 `cmd/main` 用的是同一套公开接口，已实测可
编译运行）：先把包和版本填进内存注册表，再对根包求解；成功用
`report` 渲染版本清单，失败渲染冲突解释。

```moonbit
fn v(s : String) -> @version.Version {
  match @version.Version::parse(s) {
    Ok(x) => x
    Err(e) => abort("bad version '\{s}': \{e}")
  }
}

fn r(s : String) -> @range.Range {
  match @range.Range::parse(s) {
    Ok(x) => x
    Err(e) => abort("bad range '\{s}': \{e}")
  }
}

fn pv(
  name : String,
  version : String,
  deps : Array[(String, String)],
) -> @registry.PackageVersion {
  let converted : Array[(String, @range.Range)] = []
  for (d, dr) in deps {
    converted.push((d, r(dr)))
  }
  @registry.PackageVersion::new(name, v(version), converted)
}

fn main {
  let reg = @registry.Registry::new()
  reg.add(pv("app", "1.0.0", [("lib", "^1.0.0")]))
  reg.add(pv("lib", "1.0.0", []))
  reg.add(pv("lib", "1.4.0", []))
  reg.add(pv("lib", "2.0.0", []))
  match @solver.solve(reg, "app", r("1.0.0")) {
    Ok(sol) => println(@report.describe_solution(sol))
    Err(e) => println(@report.explain_failure(e))
  }
}
```

输出：

```text
app 1.0.0
lib 1.4.0
```

## 模块结构

五个库包加一个命令行示例，依赖方向自底向上：

| 包 | 职责 |
|---|---|
| `version` | SemVer 版本号的解析、比较与显示，全项目的值类型地基。 |
| `range` | 版本区间集合的表示、运算（并/交/补/子集）与约束字符串解析，为求解器的 Term 提供版本集合。 |
| `registry` | 包注册表抽象：包名 → 版本列表 → 每版本的依赖清单，与数据源解耦（v1 为内存实现）。 |
| `solver` | PubGrub 求解主循环：不兼容集管理、单元传播、冲突推导与学习、决策与回跳；输出解或推导图。 |
| `report` | 把推导图渲染成人话冲突解释文本；SAT 时输出按包名排序的版本清单。 |
| `cmd/main` | 命令行示例：内置两个场景，演示求解与解释的完整输出。 |

算法取舍、模块边界与范围切割见设计文档：
[docs/design.md](docs/design.md)。

## 验证方法

求解器的正确性不靠「看起来对」，本项目用三层验证：

1. **分层测试**：基础包（version/range）有覆盖规范边界的单元
   测试（如 semver.org 官方 prerelease 比较链）；solver 有移植自
   pubgrub-rs 经典场景的固定用例（菱形依赖、冲突回溯、循环依赖、
   根冲突等）。
2. **暴力对拍属性测试（核心防线）**：用固定种子随机生成小注册表
   （包数 2–4、每包 1–3 个版本、随机依赖与范围），同一题同时喂给
   求解器与一个独立的暴力枚举 oracle：求解器报 SAT，则其解必须
   通过全部约束校验且暴力也能找到解；报 UNSAT，则暴力必须无解。
   提交版测试含 **300 个随机用例全部一致**（另做过一次性 1000 例
   压力跑，同样全一致；该压力跑未固化为提交版测试）。复现方式：
   对拍即测试 `property: solver agrees with brute force on random
   registries`（`solver/brute_force_test.mbt`，种子由用例下标派生、
   固定可复现），随 `moon test` 一同运行；`moon test` 的原始输出、
   关键测试清单与关键解释文本断言见
   [docs/design.md](docs/design.md) 附录。
3. **bug 回归固化**：开发中每修掉一个 bug，先把触发它的最小
   注册表固化成命名测试再修。对拍曾在第 184 例抓到一个真实 bug：
   Term 关系最初按纯集合代数实现，但 PubGrub 的 Term 代数是
   **极性感知**的（负项允许包未被选中，混合极性的子集/矛盾判断
   必须分情况处理），纯集合版会在带环回依赖的注册表上误报 SAT；
   该用例已固化为回归测试 `regression case 184`，保证不复活。

## 当前状态与路线图

- ✅ v1 核心完成：五包 + CLI 示例 + 三层验证（2026 MoonBit
  黑客松第二赛季度参赛项目）；
- 🚧 发布 mooncakes（0.1.0，尚未发布）；
- 📋 v2：mooncakes 索引适配（以真实生态注册表为数据源）、与
  `moon` 工具的集成探索、npm 式 prerelease 门控等更丰富的
  约束语法。

## 本地开发

```sh
moon test   # 跑全部测试
moon run cmd/main            # 跑示例
moon fmt    # 格式化
moon info   # 更新各包的 .mbti 接口文件
moon build  # 构建
```

## 许可证

Apache-2.0
