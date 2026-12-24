# V2 M4 验收记录（前半段）

## 验收范围

本轮覆盖空牧场删除保护、经营收支 BvA 性能门槛、独立 PostgreSQL schema 迁移预演，以及 Web 构建和 M1/M2/M3 定向 Playwright 验收。没有修改业务后端逻辑。

## 空牧场删除保护

`backend/internal/ranch_zone/service.go` 的删除前检查已覆盖以下 V2 业务表：

- `enterprises`、`fixed_assets`、`livestock_movements`
- `farm_tasks`、`task_cost_items`
- `finance_accounts`、`budget_plans`、`budget_lines`、`finance_transactions`

原有牧场区域、畜群、设备、羊只、测毛批次和测毛记录检查继续保留。新增集成测试逐表插入记录并确认删除返回 `RANCH_NOT_EMPTY`，另验证只有 owner 成员的空牧场可成功删除。

## BvA 性能验收

本地 PostgreSQL 集成测试向一个独立测试牧场写入恰好 5,000 条 `budget_lines` 和 5,000 条 `finance_transactions`。针对四种权限与现金筛选组合各发起 40 次报表请求，按请求总耗时计算 P95。

| 敏感权限 | cash_only | P95 | 门槛 |
| --- | --- | ---: | ---: |
| true | false | 23.03 ms | < 300 ms |
| true | true | 13.33 ms | < 300 ms |
| false | false | 19.21 ms | < 300 ms |
| false | true | 14.02 ms | < 300 ms |

四种组合均通过。本轮未发现需新增索引或调整报表 SQL 的性能问题。该结果来自本机测试 PostgreSQL，不能替代 staging 或生产同规格环境复测。

## 全量迁移预演

新增数据库集成测试在 `TEST_DATABASE_URL` 指向的 PostgreSQL 测试库中建立隔离 schema，顺序执行 `000001` 至 `000012`，写入 V1 风格牧场、受邀成员和带前导零耳标的测毛记录，再继续执行 `000013` 至 `000015`，最后由生产迁移器执行 `000016`。

验证结果如下：

- 全量正向迁移成功，旧牧场邀请状态及摘要保留。
- 历史测毛记录、耳标 `00123` 和记录正文保留。
- 九张 V2 运营与财务表均存在。
- 迁移现有集成测试同时验证重跑幂等、租户复合约束及索引约束行为。

这属于独立 schema 上的迁移预演准备验证。正式 staging 生产快照的脱敏、迁移和回滚演练尚未执行。

## 回滚注意事项

本仓库当前迁移以正向 SQL 为主，未为 `000013` 至 `000016` 提供经验证的自动 down migration。预演和发布前应先备份数据库并校验恢复可用。升级后若需回退，优先恢复升级前备份至隔离环境核对，不要直接删除财务表、约束或索引，以免破坏任务成本关联及存量引用。任何前滚修复都应另行编写迁移并先在快照库验证。

## 测试结果

- `go test ./... -count=1` 通过，包含 M3-C 收据上传和新增 M4 删除、BvA、迁移集成测试。
- `go vet ./...` 通过。
- OpenAPI 与已注册路由精确匹配测试通过。
- `apps/web_admin` 的 `pnpm typecheck`、`pnpm lint`、`pnpm build` 全部通过。
- M1 定向 Playwright 通过，覆盖固定资产创建、成本脱敏、畜群异动和数羊仪重复确认。
- M2 定向 Playwright 通过，覆盖任务指派、`assigned_only` 可见性、完工费用录入和管理员复核。
- M3 定向 Playwright 通过，覆盖澳洲模板应用、预算方案和驱动预算行保存、待审流水补选科目确认、BvA 预算/实际展示，以及 `finance.sensitive=false` 下的 `LABOUR` 和全盘净收支隐藏。
- M1/M2/M3 E2E 交互定位使用 `data-testid`，没有通过可见文案执行点击或选择。
