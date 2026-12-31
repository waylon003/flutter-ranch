# 12 · Flutter 端公共交互组件与高级体验升级清单（Codex 实施规范）

- **日期**：2026-12-17
- **适用仓库**：`E:/moxton-Ranch-rebuild`
- **目标范围**：仅限 Flutter 端——`packages/ranch_ui/`、`packages/ranch_features/`、`packages/plugin_wool_analyzer/`、`packages/plugin_ai_camera/`、`apps/ranch_app/`。
- **协作红线**：
  - 严禁修改 `backend/` 与 `apps/web_admin/`；不破坏既有 `/api/v1` 接口契约、本地 Drift 数据库结构及离线同步/ACK 不变量。
  - **开始编码前必须阅读**：`.agents/skills/moxton-flutter-ui/SKILL.md`、`packages/ranch_ui/lib/src/moxton_theme.dart`、`packages/ranch_ui/lib/src/moxton_components.dart`、`packages/ranch_ui/lib/ranch_ui.dart`。
  - 所有用户可见文案必须走 `packages/ranch_ui/lib/l10n/app_zh.arb` 与 `app_en.arb` 国际化，严禁硬编码中英文字符串。

---

## 0. 现状诊断与“高级感”交互设计准则

### 0.1 当前代码实查出的系统性短板

通过对 Flutter 全仓代码审计，当前视觉 Token 底座（深炭黑四阶层次 + 克制品牌橙）已搭好，但**公共交互层严重缺失**，导致实际使用手感偏向“工程师 Demo”：

1. **错误提示失礼且状态残留（典型痛点）**：
   - [identity_pages.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_features/lib/src/identity_pages.dart#L21-L37) 的 `identityFailure()` 把面向后端排障的 `请求编号：{requestId}` 无条件拼在所有错误正文后面——连密码输错、格式不对、限流这种普通 4xx 操作错误也会在登录页甩出一串冷冰冰的 UUID；
   - [identity_pages.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_features/lib/src/identity_pages.dart#L456-L550) 中用户在账号/密码框重新编辑输入时**不清除 `_error`**，导致失败提示与请求编号一直残留在页面上；
   - 错误展示普遍是裸红色 `<Text>`（如 `IdentityScaffold#L189-L198`、`RanchSignInPage#L608-L621`），无语义容器与进出场过渡，直接把页面布局撑跳。
2. **Loading 层完全碎片化且造成布局抖动**：
   - 全仓散落 **21 处裸 `LinearProgressIndicator`**（12 个文件）和 **12 处裸 `CircularProgressIndicator`**（10 个文件）；
   - `RanchStateView`（[ranch_states.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_ui/lib/src/ranch_states.dart#L81-L83)）的 loading 态无视 `title`/`description`，只渲染一个默认 Material 菊花圈；
   - 缺少骨架屏（Skeleton）、按钮内联加载态、零抖动顶部刷新条与阻塞式全屏任务浮层。
3. **弹窗与轻提示各自为战**：
   - 全仓散落 **16 处手写裸 `showDialog + AlertDialog`**（9 个文件），按钮顺序、危险色、文案规范不统一；
   - 全仓散落 **15 处裸 `ScaffoldMessenger.of(context).showSnackBar(...)`**（10 个文件），无语义色/图标、无队列防堆积（连续触发会排队卡十多秒）。
4. **缺少原生“高级感”细节**：
   - 全仓 **0 处 `HapticFeedback`** 触觉反馈；
   - 41 处裸 `MaterialPageRoute`、状态切换无 `AnimatedSwitcher` 平滑过渡；启动页 `RanchSplashPage` 静止干瘪；法务条款页裸露 Markdown 源码（`#` / `**`）。

### 0.2 Moxton 高级交互 5 条硬准则

1. **克制工业仪器美学**：延续炭黑四阶层次（`#101010` / `#1B1B1B` / `#242424` / `#343434` 细描边）+ 品牌橙 10% 克制原则；拒绝大面积毛玻璃、霓虹发光、花哨渐变和廉价弹跳动效。
2. **零布局抖动（Zero Layout Shift）**：顶部刷新条用 `Stack` 叠加、按钮 Loading 保持等宽、错误横幅平滑展开，禁止元素突兀插入把下方表单推跳。
3. **对用户说人话，隐藏工程噪音**：常规 4xx 业务错只展示温和清晰的行动指引；`request_id` 仅属于 5xx / 未知系统故障的弱化可复制诊断信息。
4. **即时自愈与防误触**：用户一改输入就自动清掉过期报错；关键异步动作防重复点击；破坏性弹窗提供明确动词与语义红确认按钮。
5. **微动效 + 轻触感 + 无障碍兼顾**：所有动效保持 `150–240ms` `Curves.easeOutCubic`，一律尊重 `MediaQuery.disableAnimationsOf(context)`；保持 `48×48dp` 最小触控区与 `1.3x` 字体防溢出。

---

## 1. P0 · 公共交互组件底座重构（先沉淀至 `packages/ranch_ui/`，再全量替换）

### P0-1 · 重构错误模型与内联反馈横幅（彻底解决「请求编号残留」）

- **新建 / 改造位置**：
  - `packages/ranch_ui/lib/src/moxton_feedback.dart`（新增 `MoxtonInlineAlert`、`MoxtonErrorBanner`）
  - `packages/ranch_features/lib/src/identity_pages.dart`（重构 `identityFailure`、`IdentityScaffold`、`RanchSignInPage` 及其他表单页）
- **核心设计规范**：
  1. **错误分级与 `request_id` 展示规则（必须严格执行）**：
     - 将 `identityFailure` 升级为返回结构化 `MoxtonFailureNotice(message, {code, requestId, showDiagnostic, retryable})`（保留纯字符串辅助方法兼容旧调用点，但**纯字符串默认不再拼接 `requestId`**）：
     - **4xx 常规业务错误**（`FailureKind.unauthorized`、`validation`、`forbidden`、`rateLimited`、`conflict`、`network`）：**绝不在界面上显示 `请求编号 / Request ID`**，仅展示简洁明了的用户文案；
     - **5xx 服务端异常或未知故障**（`FailureKind.server` / `FailureKind.unknown` 且 `requestId != null`）：不在正文里裸拼换行，而是在 `MoxtonInlineAlert` 底部以极小号弱灰胶囊展示「诊断码 · 前 8 位 + 复制图标」（点击复制到剪贴板并轻提示「已复制诊断码」），仅在用户需要联系客服时使用。
  2. **统一内联横幅组件 `MoxtonInlineAlert`**：
     - 支持 5 种语义类型：`error`（红）、`warning`（琥珀）、`offline`（冷蓝/灰）、`info`（信息蓝）、`success`（柔和绿）；
     - 视觉外观：语义色 `10%` 低透明底 + `1dp` 语义色 `32%` 描边 + `14dp` 圆角 + 左侧 `18dp` 语义图标 + 中间主文案（可选次级说明 + 可选 5xx 诊断码复制微章）+ 右侧可选「重试」或「× 关闭」按钮；
     - 进出场使用 `AnimatedSize` + `AnimatedSwitcher`（`200ms`，无障碍降级 `Duration.zero`），平滑展开不生硬撑跳。
  3. **输入即消错（根治登录页与所有表单页错误残留）**：
     - `RanchSignInPage` 中 `_identifier`、`_secret`、`_newPassword` 的 `onChanged` 以及勾选协议开关变动时，若当前 `_error != null`，**立即 `setState(() => _error = null)`**；
     - 同步检查账号设置、邀请成员、创建/编辑牧场、添加设备、意见反馈等所有表单页，确保修改任意输入或关闭重新打开弹窗后不残留上一次的失败状态。

---

### P0-2 · 建立四层 Loading 体系（消灭 21 处裸进度条与 12 处裸菊花圈）

在 `packages/ranch_ui/lib/src/moxton_loading.dart` 统一沉淀 4 类组件并从 `ranch_ui.dart` 导出：

| 层级 | 组件名 | 适用场景 | 高级感视觉与交互规格 |
|---|---|---|---|
| **L1 · 按钮内联加载** | `MoxtonButton`（支持 `primary` / `secondary` / `destructive` / `ghost` 变体 + `loading` 属性） | 登录、保存、提交反馈、邀请、连接设备等所有触发异步请求的按钮 | `loading == true` 时自动拦截重复点击；按钮保持原高度（`48–54dp`）与最小宽度不收缩抖动；通过 `AnimatedSwitcher` 淡切为紧凑 `18dp` 细环（`strokeWidth: 2`）+ 可选加载中文案（如「登录中…」），色彩与按钮前景色严格匹配 |
| **L2 · 暗色仪器骨架屏** | `MoxtonSkeletonBox`、`MoxtonSkeletonCard`、`MoxtonSkeletonList` | 首页缓存初始化、报告页首载、分区管理列表、成员列表、设备历史加载 | **禁止首屏干转一个默认圆圈**；用自定义 `AnimationController` 驱动微弱斜向扫光，基色 `MoxtonColors.surface`（`#1B1B1B`）→ 高光 `MoxtonColors.surfaceRaised`（`#242424`）→ 微亮 `#2C2C2C`（周期 `1400ms`，系统减弱动画时静止显示静态占位块），视觉沉稳克制 |
| **L3 · 零抖动顶部进度条** | `MoxtonTopProgressBar` | 有缓存数据时的后台静默刷新（地图刷新、报告刷新、切换牧场刷新、`IdentityScaffold` busy） | 固定 `2dp` 极细品牌橙线性进度条；通过 `Stack` 贴合在 AppBar 底部或容器顶部边缘覆盖显示，**严禁在 `Column` 顶部条件插入 `LinearProgressIndicator` 导致整页内容上下抖动** |
| **L4 · 阻塞式任务浮层** | `MoxtonLoadingOverlay` + `runWithMoxtonLoading(...)` | 导出 PDF/长图、批量上传/备份、删除牧场/分区、切换牧场等不可中途误触打断的操作 | 深炭黑半透明遮罩（`Color(0xB3101010)`）+ 居中紧凑炭黑卡片（`surfaceRaised` + `1dp` 细边 + `20dp` 圆角 + 品牌橙细环或确定进度环 + 清晰的阶段文案如「正在生成报告…」+ 可选百分比 + 可选「取消」按钮），支持 `PopScope` 控制返回键拦截 |

- **同步改造 `IdentityScaffold`**（[identity_pages.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_features/lib/src/identity_pages.dart#L161-L206)）：
  - 移除内部直接塞在 `Column` 第一行的裸 `LinearProgressIndicator` 与裸红字 `Text`；
  - 改为在 `Stack` 顶部叠加 `MoxtonTopProgressBar(visible: busy)`，错误区统一使用 `MoxtonInlineAlert`（带关闭/重试与诊断码分级）。

### 骨架屏与实际页面对齐

- [ ] 首页目前用整行灰块和两张纵向通用卡片占位。按实际的牧场切换与扫码栏、地图卡片、横向分区胶囊、设备卡片网格逐区对齐，复用内容态的边距、地图高度、列数和大小卡布局。
- [ ] 逐页核对分区、成员、设备历史和报告。列表行、指标和图表各自按实际结构占位。已有缓存时保留内容，刷新只显示顶部进度条。
- [ ] 在同一屏宽、中英文及 1.0× / 1.3× 字号下成对截图，对比首载和数据就绪时的主要边界与首行位置，确认切换时没有可避免的跳动。

以上待办留到统一视觉调整时处理，当前优先完成[账号与登录基础能力](13-账号与登录基础能力清单.md)。

---

### P0-3 · 统一轻提示体系 `MoxtonToast`（替换 15 处裸 `SnackBar`）

- **位置**：`packages/ranch_ui/lib/src/moxton_toast.dart`
- **接口设计**：
  ```dart
  enum MoxtonToastType { info, success, warning, error }

  void showMoxtonToast(
    BuildContext context,
    String message, {
    MoxtonToastType type = MoxtonToastType.info,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(seconds: 3),
  });
  ```
- **规格要求**：
  1. **防连弹堆积**：弹出前自动调用 `ScaffoldMessenger.of(context).clearSnackBars()`（或采用受控 Overlay 单例），杜绝连续操作后 5 条旧提示排队卡屏幕。
  2. **统一工业胶囊视觉**：深炭黑抬升底（`MoxtonColors.surfaceRaised`）+ `1dp` 细描边（语义色 `36%` 透明或 `MoxtonColors.border`）+ 左侧 `18dp` 语义图标（成功绿勾、警告琥珀叹号、错误红叉、信息蓝点）+ 最多 2 行高对比主字 + 可选右侧操作按钮；外边距留足底部安全距，避免遮挡底部导航或悬浮编辑栏。
  3. **全仓替换**：替换 `apps/ranch_app/lib/main.dart`、`identityMessage`、`camera_page.dart`、`plugin.dart`、`report_widgets.dart`、`scanner_page.dart`、`add_device_hub.dart`、`device_binding.dart`、`home_device_cards.dart`、`ranch_pages.dart` 共 15 处裸 `SnackBar`。

---

### P0-4 · 统一弹窗组件 `showMoxtonConfirmDialog`（替换 16 处裸 `AlertDialog`）

- **位置**：`packages/ranch_ui/lib/src/moxton_dialog.dart`
- **规格要求**：
  1. 提供 `showMoxtonConfirmDialog`（确认/取消双按钮）与 `showMoxtonNoticeDialog`（单按钮知悉提醒），统一使用 `useRootNavigator: true` 与深炭黑暗幕（`barrierColor: Color(0xB8000000)`）。
  2. **视觉结构**：
     - 顶部紧凑图标徽标（危险操作用柔和红底圆框 + 红色警示图标，常规确认用中性/橙色微底圆框 + 图标）；
     - 标题（`titleLarge`）+ 正文说明（`bodyMedium`，清晰行高 `1.45`）；
     - **底部等宽双按钮行**（间距 `12dp`）：左为 `OutlinedButton`（取消），右为 `FilledButton`（**必须传具体动词**如「删除分区」「停止同步」「重置计数」「退出登录」，禁止写泛化的「确定」）；当 `destructive: true` 时，右侧主按钮使用语义红（`MoxtonColors.error` 底 + 深色高对比字）。
     - 支持 `barrierDismissible: false` 防止高危确认或进行中弹窗被误点遮罩关掉；支持 `async` 确认回调内自动切换确认按钮为 `loading` 态（防连点提交）。
  3. **全仓替换**：替换 `camera_page.dart`、`cloud_photo_actions.dart`、`plugin.dart`、`report_widgets.dart`、`scanner_page.dart`、`identity_pages.dart`、`ranch_map_workspace.dart`、`ranch_maps.dart`、`zone_editor.dart` 中全部 16 处裸 `AlertDialog`。

---

## 2. P1 · 质感进阶：状态容器、弹层、表单、触感与微动效

### P1-1 · 全面重构 `RanchStateView` 与 `RanchEmptyState`

- **位置**：[ranch_states.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_ui/lib/src/ranch_states.dart)
- **改造要求**：
  1. **`RanchViewState.loading`**：不再无视 `title` 只返回默认 `CircularProgressIndicator`。支持可选 `loadingBuilder`（供页面传入对应结构的骨架屏），缺省时显示居中的品牌细环 + 轻柔 `title` 文案。
  2. **`RanchViewState.error / offline`**：不再丢弃 `description`，也不再画裸 `Row`。改为：
     - 有 `content` 时：顶部展示紧凑型 `MoxtonInlineAlert`（保底展示已有缓存内容，不遮盖全页）；
     - 无 `content` 时：居中展示结构化恢复态（语义图标圆框 + `title` + `description` + 明确的重试按钮）。
  3. **`RanchEmptyState`**：为图标加上 `56dp`（page 级）/`44dp`（section 级）的炭黑抬升圆形容器（`surfaceRaised` + `1dp` 细描边）包裹图标，文字最大宽限 `280dp` 居中排版，按钮层级与文案清晰优雅。
  4. **状态过渡**：内部用 `AnimatedSwitcher(duration: 200ms)` 平滑衔接五态切换（尊重 `disableAnimations`）。

### P1-2 · 底部弹层与标准化选择器升级

- **位置**：[moxton_components.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_ui/lib/src/moxton_components.dart#L565-L606)
- **改造要求**：
  1. **升级 `showMoxtonSheet`**：
     - 约束最大高度 `88%` 屏幕高度，支持可选固定 `title` / `subtitle` 与固定底部 `footer`（如保存/应用主按钮），仅中间内容区滚动，确保长列表或键盘弹起时主操作按钮始终可见不滚丢；
     - 顶部圆角处增加极细 `1dp` 顶部描边与深色半透明遮罩（`Color(0xB3000000)`），层次更高级。
  2. **新增通用选择器 `showMoxtonPickerSheet<T>`**：
     - 内置可选搜索框、清空选项与高亮选中项样式（选中项采用 `MoxtonColors.surfaceSelected` 圆角卡 + `1dp` 橙色微边 + 品牌橙对勾，而非单调平铺 `ListTile`）；
     - 统一替换牧场切换（`_RanchSwitcherSheet`）、地图图层选择（`_chooseMapType`）、报告筛选（`_FilterOptionSheet`）、移动分区等全部底部列表选择器。

### P1-3 · 登录页与表单/文档页体验精修

- **登录页（`RanchSignInPage`）**：
  - 清理 [moxton_components.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_ui/lib/src/moxton_components.dart#L240-L303) 中未使用的废弃组件 `MoxtonSignInCard`（避免设计系统里留死代码误导后续开发）；
  - 输入框支持有内容且聚焦时显示柔和的「一键清除 ×」按钮；错误态使用 `MoxtonInlineAlert` 并在任意输入变动时自动清除；
  - 协议加载期间使用柔和微文字/小型加载指示器，仅加载失败时才展示「重新加载条款」操作，不平时挂着一个突兀的蓝橙大按钮；
  - 协议文案与可点击链接保留清晰间距与品牌橙下划线；登录主按钮升级为 `MoxtonButton`；
  - 验证码倒计时按钮使用 `tabularFigures()` 等宽数字，倒计时绝不抖动。
- **启动页（`RanchSplashPage`）**：
  - 为居中 `MoxtonBrandMark` 增加克制的呼吸淡入与底部极细进度微光（尊重减弱动画），摆脱死板静态首帧。
- **法务条款页与意见反馈页（[system_pages.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_features/lib/src/system_pages.dart)）**：
  - `RanchLegalPage`（L69、L76）：引入安全轻量 Markdown 渲染（或标准 Flutter Markdown 组件）替换裸 `SelectableText`，让服务条款与隐私政策标题/段落/列表清晰排版；
  - `RanchFeedbackPage`（L175-L180）：补齐 `category` 胶囊选择（`bug / hardware / feature / ux / other`，与 Go 后端和 Web 后台对齐），上传附件时显示清晰的加载进度而不是整页只挂一条细线。

### P1-4 · 触觉反馈（`MoxtonHaptics`）与页面转场微动效

- **新增 `packages/ranch_ui/lib/src/moxton_haptics.dart`**：
  - 封装 `MoxtonHaptics.selection()`、`light()`、`medium()`、`warning()`（内部做异常静默保护，兼容无马达设备/桌面测试环境）；
  - 挂载到高频关键触点：底部 Tab 切换、分区胶囊切换、筛选选中、长按设备卡进入多选编辑态、扫码成功识别、删除确认、表单校验失败。
- **新增 `MoxtonPageRoute`（`packages/ranch_ui/lib/src/moxton_transitions.dart`）**：
  - iOS 保持原生 `CupertinoPageRoute` 侧滑手势体验；Android 提供平滑的 `220ms` 微位移（`6%` 水平滑入）+ 淡入转场，告别生硬默认跳切；在主题 `pageTransitionsTheme` 中全局配置，无需逐一修改 41 处 `MaterialPageRoute` 即可全 App 生效！
- **统一刷新控件视觉**：
  - 给所有 `RefreshIndicator` 统一配置深炭黑底（`MoxtonColors.surfaceRaised`）+ 品牌橙指示器（`MoxtonColors.accentBright`），杜绝刺眼的默认白圆底。

---

## 3. Wave 3 · 可顺手一并收口的高优 App 缺陷（独立提交，不耦合组件重构）

以下 2 项在同次代码审查中已精准定位，建议在公共组件重构完成后作为独立 Wave 3 一并收口：

1. **修复 `RanchVersionGuard` 强更未比对版本号的 P0 致命 Bug**（[system_pages.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_features/lib/src/system_pages.dart#L341-L373)）：
   - 接入 `package_info_plus` 读取当前 App 的 `version` 与 `buildNumber`，与 `/api/v1/system/app-version` 返回的 `latest_version` 做严谨的版本号大小比较（支持 `x.y.z` 与 `x.y.z+build`）；
   - **仅当 `installed < latest` 且 `force_update == true` 时**才展示强制升级拦截页；当 `installed >= latest` 时绝不拦截；
   - 补充单元测试覆盖：低于最新版+强更（拦截）、等于最新版+强更（放行）、高于最新版+强更（放行）、低于最新版+非强更（放行）。
2. **修复 App 卫星地图分区名称不显示 + 补混合图层 + 全屏地图折叠式地址/经纬度搜索**：
   - 在 [zone_map_bitmaps.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_features/lib/src/zone_map_bitmaps.dart#L72-L267) 新增 0 设备分区的轻量名称胶囊 `zoneNameBadge(...)`；
   - 放开 [ranch_maps.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_features/lib/src/ranch_maps.dart#L242-L268)（首页小地图）与 [ranch_map_workspace.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_features/lib/src/ranch_map_workspace.dart#L187-L210)（全屏地图）中仅 `deviceCounts > 0` 才渲染 Marker 的限制，并在首页地图也展示简洁分区名；同步给离线轮廓 `RanchOfflineOutline` 补上分区名称；
   - `_chooseMapType`（[ranch_map_workspace.dart](file:///E:/moxton-Ranch-rebuild/packages/ranch_features/lib/src/ranch_map_workspace.dart#L23)）增加 `MapType.hybrid`（卫星+路网地名）；
   - 全屏地图（`RanchMapWorkspacePage`）与划区页（`RanchZoneEditorPage`）右上角增加默认收起的 **🔍 搜索图标**，点击展开紧凑悬浮搜索栏，同时支持 **Google Places 地址联想**（直接复用已有 `ranchIdentityControllerProvider.addressAutocomplete / addressDetails`）与 **直接输入经纬度（如 `-34.512, 148.921`）** 飞到目标坐标。

---

## 4. 实施波次与强制验收门槛

### 推荐分波次推进

- **Wave 1（`packages/ranch_ui` 公共组件沉淀）**：落地 `MoxtonInlineAlert`、`MoxtonButton`、`MoxtonSkeleton*`、`MoxtonTopProgressBar`、`MoxtonLoadingOverlay`、`showMoxtonToast`、`showMoxtonConfirmDialog`、`showMoxtonPickerSheet`、`MoxtonHaptics`、`pageTransitionsTheme` 与重构后的 `RanchStateView / RanchEmptyState / showMoxtonSheet`，补齐 `ranch_ui` 单测与双语 `.arb`。
- **Wave 2（全 App 替换与登录/反馈/法务精修）**：重构 `identityFailure`（隐藏 4xx 请求编号 + 5xx 可复制诊断码）、修复登录页与全部表单页输入自动消错、全量替换 15 处裸 `SnackBar` / 16 处裸 `AlertDialog` / 33 处裸进度指示器、升级法务 Markdown 渲染与反馈分类、接入触感与骨架屏。
- **Wave 3（高优缺陷顺手收口）**：修复 `RanchVersionGuard` 版本比对 P0 Bug + 补全卫星地图分区名称 / 混合图层 / 全屏折叠式地址坐标搜索。

### 必过验收门槛

1. **静态与格式**：仓库根目录执行 `melos exec -- flutter analyze --no-pub` 零警告/零错误，`dart format --output=none --set-exit-if-changed apps/ranch_app packages` 零格式差异。
2. **全量自动化测试**：`melos exec --concurrency=2 -- flutter test` 全部通过（并补充针对 `MoxtonInlineAlert`、4xx 不展示请求编号 / 5xx 展示可复制诊断码、登录重输自动消错、`MoxtonToast` 防堆积、`RanchVersionGuard` 版本比较、地图 0 设备分区名显示的专项单测/Widget 测试）。
3. **多状态真机 / AVD 截屏验收**（严格遵守 `.agents/skills/moxton-flutter-ui/SKILL.md#4.2`）：
   - 核验登录页（正常态、4xx 报错无请求编号、重输消错、按钮 loading 态）、首页（骨架屏加载、地图显示所有分区名、Toast 样式）、确认弹窗（常规 + 危险红）、底部选择器、报告页、法务条款渲染、以及 `en-AU` 与 `1.3x` 大字号无 `RenderFlex overflow`。
4. **范围确认**：未修改 `backend/`、`apps/web_admin/`，不破坏任何既有业务契约。

---

## 5. 可直接发给 Codex 的启动提示词

> 复制以下整段发给 Codex，即可直接按本清单推进重构：

```text
请先阅读 `E:/moxton-Ranch-rebuild/docs/12-Flutter端公共组件与交互体验升级清单.md` 以及 `.agents/skills/moxton-flutter-ui/SKILL.md` 和 `packages/ranch_ui/lib/src/{moxton_theme.dart,moxton_components.dart,ranch_states.dart}`。

我们需要系统性升级 Flutter App 的公共交互组件与体验质感（目标：克制高级的深炭黑工业仪器感，零布局抖动、零工程噪音泄露），严格限制改动在 Flutter 端（`packages/ranch_ui/`、`packages/ranch_features/`、`packages/plugin_wool_analyzer/`、`packages/plugin_ai_camera/`、`apps/ranch_app/`），严禁改动 `backend/` 与 `apps/web_admin/`，所有文案必须走 `.arb` 国际化。

请严格按文档第 4 节分三个波次推进：
1. **Wave 1（`packages/ranch_ui` 沉淀公共交互体系）**：
   - 新增统一组件并导出：`MoxtonInlineAlert`（5 态语义横幅 + 平滑进出场 + 可选 5xx 可复制诊断码）、四层 Loading（`MoxtonButton` 内联加载、`MoxtonSkeleton*` 暗黑微扫光骨架屏、`MoxtonTopProgressBar` 2dp 零抖动顶部叠层进度条、`MoxtonLoadingOverlay` / `runWithMoxtonLoading` 阻塞任务浮层）、`showMoxtonToast`（语义图标 + 自动清队列防堆积）、`showMoxtonConfirmDialog` / `showMoxtonNoticeDialog`（统一图标徽标 + 底部等宽明确动词按钮 + 危险红）、`showMoxtonPickerSheet`（固定头尾 + 柔和橙底选中项）、`MoxtonHaptics` 触觉反馈封装、主题级 `pageTransitionsTheme` 平滑转场，以及重构 `RanchStateView` 与 `RanchEmptyState`（支持骨架屏、保留 description、`AnimatedSwitcher` 过渡）。
   - 清理废弃未用的 `MoxtonSignInCard`，补齐 `ranch_ui` 单元测试。

2. **Wave 2（全 App 替换与核心交互精修）**：
   - 重构 `identityFailure`：4xx 常规业务错误绝不展示 `请求编号 / Request ID`；仅 5xx/未知故障通过 `MoxtonInlineAlert` 弱化可复制诊断码展示。
   - 修复登录页 `RanchSignInPage` 及全 App 表单页：用户在输入框重新输入时立即自动清除过期 `_error`，彻底解决失败残留；升级 `IdentityScaffold` 使用顶部叠加进度条与 `MoxtonInlineAlert`；升级启动页 `RanchSplashPage` 微妙呼吸动效。
   - 全量替换散落的 15 处裸 `SnackBar`、16 处裸 `AlertDialog` 和 33 处裸进度指示器；在高频触点接入 `MoxtonHaptics`；为 `RanchLegalPage` 补安全 Markdown 渲染、为 `RanchFeedbackPage` 补 `category` 分类选择。

3. **Wave 3（高优缺陷顺手收口）**：
   - 修复 `RanchVersionGuard` 强更未比对本机版本号的 P0 致命 Bug（接入版本比较，仅 `installed < latest && force_update` 时拦截，补单测）。
   - 修复 App 卫星地图（首页 `RanchMapCard`、全屏 `RanchMapWorkspacePage` 与离线轮廓 `RanchOfflineOutline`）缺失分区名称的问题（含 0 设备分区），图层增加 `hybrid`，并在全屏地图/划区页右上角增加默认收起的 🔍 搜索按钮（复用现有后端 `/system/address-autocomplete` 与 `/system/address-details` + 支持经纬度直跳）。

每完成一个波次请跑通 `melos exec -- flutter analyze --no-pub`、`dart format --set-exit-if-changed` 与 `melos exec --concurrency=2 -- flutter test`，最后按 `moxton-flutter-ui` 技能要求执行多状态（中英文、1.3x 字号、报错态、加载态、空态、弹窗与地图）截图自检并如实汇报验收结果。
```
