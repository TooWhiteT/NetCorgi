---
title: NetCorgi 文档
type: overview
status: active
last_verified: 2026-12-30
---

# NetCorgi 文档

[实施文档](NetCorgi-实施文档.md)为可编辑的设计稿，[PDF](NetCorgi-实施文档.pdf)用于评审。当前实现进度见[仓库首页](../README.md)。

- 接入者可先看[最小接入](NetCorgi-实施文档.md#01-最小接入)和[界面与路由](NetCorgi-实施文档.md#02-界面与路由)。
- 开发者可按[首版任务清单](NetCorgi-任务拆分.md)选择任务，查阅[包与实例](NetCorgi-实施文档.md#03-包与实例)和[规则接口](NetCorgi-实施文档.md#04-规则接口)。
- Mock JSON 导入导出与 AI Skill 的[实施方案](NetCorgi-Mock导入导出与AI-Skill实施方案.md)说明交换格式和导入行为。[开发任务清单](NetCorgi-Mock导入导出与AI-Skill任务拆分.md)按 M1–M6 列出前置依赖、验收条件和回归用例分工。
- [M4 手机操作验收记录](NetCorgi-Mock导入导出-M4验收.md)列出 Android 与 iOS 的系统文件、剪贴板、重启恢复、互导、构建与大文件实测结果。
- [M5 AI Skill 验收记录](NetCorgi-Mock导入导出-M5验收.md)汇总[开发端 Skill](../skills/netcorgi-mock/SKILL.md)、合成文档、订单文件、增量更新、双端命中及 26 个回归用例。
- [M6 评审整改验收记录](NetCorgi-Mock导入导出-M6验收.md)汇总 36 项回归、三轮生成、双端互导、进程重启与四组性能对照。
- 测试人员可查阅[离线演练步骤](../example/README.md)、[回归矩阵](NetCorgi-实施文档.md#11-回归矩阵)和[v0.1.0 验收记录](NetCorgi-验收记录.md)。验收记录包含模拟器范围、构建开关、性能基线和发布预检。
