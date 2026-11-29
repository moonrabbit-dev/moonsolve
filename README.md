# moonsolve

MoonBit 的 PubGrub 依赖版本求解器：不光给出能装的版本组合，
无解时还能用人话说清「谁跟谁冲突、为什么无解」。

MoonBit 官方工具链的依赖解析是 Go 式 MVS（最小版本选择），生态里
也还没有真正的版本求解器。moonsolve 用 PubGrub 算法（带冲突推导
与 Derivation Tree 解释）补上这一块，做成可嵌入任何工具的库。

## 当前状态

开发中（2026 MoonBit 黑客松第二赛季度参赛项目）。

- ✅ `version` 包：SemVer 解析、比较（semver.org 完整规则）、显示
- ✅ `range` 包：版本区间集合运算（交/并/补/子集）与约束字符串
  解析（`^`、`~`、比较符、`,` AND、`||` OR、x-range）
- 🚧 `registry` / `solver` / `report` 包：按设计文档开发中

设计与验证策略见 [docs/design.md](docs/design.md)。

## 本地开发

需要 [MoonBit 工具链](https://www.moonbitlang.com/download)。

```sh
moon test   # 跑全部测试
moon fmt    # 格式化
moon info   # 更新各包的 .mbti 接口文件
moon build  # 构建
```

## 许可证

Apache-2.0
