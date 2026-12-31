# 牧场业务现行规范

本页汇总跨端业务口径。接口字段以 [OpenAPI](03-backend-openapi-and-sync.yaml)、Go 服务和 [数据库迁移](../backend/internal/database/migrations/) 为准。构建和验收见 [后端](../backend/README.md) 与 [Web](../apps/web_admin/README.md)。[归档](archive/) 中的阶段计划、V1 设计稿及截图只记录历史。

## 地图、天气和任务

- 澳新地图面积用公顷 `ha` 和英亩 `ac`，中英文相同。保存 `area_ha`，展示按 1 ha ≈ 2.471054 ac 换算。日期、逾期判断按牧场时区。
- Google Weather 公制预报最多七天。降雨概率取日夜最大值，雨量取日夜总和。某项日夜均缺失时独立读取全天预报，缺失保留空值，零值有效。概率达到 60% 或雨量达到 5 mm 时 `rain_warning` 为真。
- [九个内置模板](../apps/web_admin/src/ranch/taskTemplates.ts) 的作业代码为 `DRENCHING`、`SHEARING`、`VACCINATION`、`ROTATIONAL_MOVE`、`FEEDING`、`SPRAY_FERTILISE`、`FENCE_WATER_REPAIR`、`DEVICE_CHECK`、`ROUTINE_CHECK`。中英文标题和操作说明由界面语言决定。
- Web 在任务新建、编辑及分区派单抽屉中置顶本牧场模板。自定义内容原样保留，不保存具体目标、指派人或日期。普通任务切换目标类型会清空旧 ID，分区派单保留当前分区或手选畜群。有默认数量单位时带入。模板名称限 80 字符，模板标题限 160 字符，创建任务时标题须在 120 字符以内。
- `/api/v1/ranches/{ranchId}/task-templates` 支持 GET 和 POST，单条路径追加 `/{templateId}` 后支持 PATCH 和 DELETE。列表仅含本牧场有效模板，按创建时间倒序。每牧场最多 30 个，超限返回 409 `TASK_TEMPLATE_LIMIT`。软删除释放名额且保留已派任务。

## 表单与金额

- 作业代码、畜种品种、畜群类别、资产子类和单位只翻译预设标签，提交标准英文或代码。自定义值不翻译。单位符号 `mL`、`L`、`g`、`kg`、`t`、`ha`、`m` 保持原样。中文单位标签为 dose（剂）、bale（捆）、bag（袋）、block（舔砖）、head（头）、hr（小时）。
- 固定资产购置、任务费用、存栏账面价值与买卖、农资和财务流水金额输入标注 (AUD)。已有多币种预算按所选计划币种标注。
- 业务线新建及切换类别时，绵羊、肉牛默认 `HEAD`，可选 `DSE`（标准羊单位）。作物、饲料、草场只选 `HA`，间接费用只选 `NONE`。打开旧记录保留原值。业务线和财务科目的行内开关仅 PATCH `is_active`，停用保留历史。
- 农资补货记现金支出，任务领用记内部消耗，避免重复记账。牲畜出售按 WHP 与 ESI 校验。

## 四类岗位与权限

服务按有效模块权限授权。岗位用于描述工作场景，数据库角色仍为 `owner`、`admin`、`operator`、`viewer`。

| 岗位与授权示例 | 任务权限 | 模板 | 经营业务线 | 财务科目 |
| --- | --- | --- | --- | --- |
| 牧场主 owner | admin，全部 | 读写 | 编辑 | 编辑，含敏感项 |
| 经理 manager，默认 admin | admin，全部 | 读写 | 编辑 | 只读，财务默认 operate |
| 工人 worker，默认 operator | operate，仅指派给本人 | 只读 | 无编辑权 | 默认无权 |
| 财务 finance，viewer 配置 task read、finance admin | read，全部 | 只读 | 编辑 | 编辑，敏感项另行授权 |

模板读取要求 `task:read`，写入要求 `task:admin`。独立财务账号若配置 `task:none` 则无任务入口与模板权限。业务线编辑要求资产或财务 admin，科目编辑要求财务 admin。普通 viewer 默认没有财务权限。私有测毛照片和数羊视频对观察员隐藏。

## 设备边界和测毛同步

Ling Next 负责公司内部账号、技术身份、租户绑定、凭据、通信、告警与 OTA。牧场端维护客户账号、牧场、分区、安装位置、用途与测毛关联。通过公开 HTTP、Webhook 或事件契约对接，禁止跨库直连。绑定、转移、解绑和状态变更保留历史，设备标识不授予访问权。Web 已移除公司后台，Go 暂留 `/api/admin/v1`，后续由内部服务代理。

板端 `batch_id` 对应 cui_batches.id 的整数，批次名为 `batch_name`。可选 `payload_sha256` 按原值回显。保留 `retest_group`、`elapsed_seconds`。分箱宽度为 `2^k`，分箱计数之和等于 `stats.points`。模式为 0=standard、1=fast、2=detailed，来源为 0=barcode、1=manual、2=temporary。
