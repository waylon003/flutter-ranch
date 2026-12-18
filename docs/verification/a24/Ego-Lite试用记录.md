# Ego Lite 与 Playwright 对照记录

试用日期为 2026-12-18。对照环境为同一份本地牧场 Web、同一独立测试账号 `manager@example.test`、相同 1912×980 视口。仅访问 `localhost`，不访问生产服务或个人网站。Ego Lite 的 Task Space 使用 `Profile 1`，该 Profile 曾在首次设置时复制 Chrome 数据，因此它并非干净的浏览器数据目录。本次只在本地站点使用测试凭据，没有读取或发送个人浏览器数据。

## 官方安装与能力确认

已阅读 [Ego Lite 官方 README](https://github.com/citrolabs/ego-lite/blob/main/README.md)、[Windows 安装说明](https://github.com/citrolabs/ego-lite/blob/main/skills/ego-browser/references/install-windows.md)、[安装说明](https://github.com/citrolabs/ego-lite/blob/main/skills/ego-browser/references/install.md)及 [ego-browser Skill](https://github.com/citrolabs/ego-lite/blob/main/skills/ego-browser/SKILL.md)。项目声明支持 Windows 10+ x64/Arm64。

本机 Ego Lite 版本为 0.6.5.39，官方 Skill 输出 2.3.1。官方安装脚本 Git blob SHA 与 GitHub 文件一致，下载的安装包经 Authenticode 验证为 `CITRO LABS PTE. LIMITED` 签名，用户批准 UAC。

官方 Skill 的 `ego-browser nodejs` 会创建独立 Agent Task Space，通过浏览器 API操作页面，不需要操作系统鼠标。它不提供 Playwright 的完整 API。Skill 明确其选择的浏览器 Profile 会共享 Cookie，因此本机只有 Profile 1 时无法达到空白浏览器数据目录级别的隔离。

## 实际对照

两种工具完成了同一组本地页面操作。

| 操作 | Ego Lite | Playwright |
| --- | --- | --- |
| 测试账号登录及进入羊群页 | 通过 | 通过 |
| 新建表单编号、名称、品种及存栏 0 填写 | 通过，取消前未提交 | 通过，取消前未提交 |
| 弹窗内容与可访问性信息 | Snapshot 显示字段、按钮、默认值及可引用元素编号 | `getByLabel` / `getByRole` 可直接定位字段与按钮 |
| 耳标精确搜索 `000731` | 返回手输来源、当前未分群、首次/最近入库时间、检测次数 2 和历史入口 | 找到相同记录；现有 Playwright 回归还覆盖搜索和调群流程 |
| 截图与布局测量 | PNG 1912×980；`documentWidth` 等于视口宽度 | PNG 1912×980；`documentWidth` 等于视口宽度 |
| 匹配搜索流程耗时 | 约 2193 ms，使用已启动的 Ego 浏览器 | 约 2276 ms，包含启动一次新的 headless Chromium |

耗时的浏览器启动条件不同，差距只有几十毫秒，不能当作 Ego 更快的证据。两张表单截图的页面布局和字段内容一致，见 [Ego 表单截图](prod-a24-flock-form.png)、[Playwright 表单截图](playwright-a24-flock-form.png)、[Ego 耳标搜索](ego-a24-tag-search.png)及[Playwright 耳标搜索](playwright-a24-tag-search.png)。

### 使用体验

- **页面识别**：Ego 的 Snapshot 能快速显示可访问名称、字段和引用编号。Playwright 的 role/label 查询更贴近现有测试代码，选择器可以与 fixtures、断言和网络拦截一起维护。
- **交互调试**：Ego 对含两个同名「新建羊群」按钮的宽泛 CSS 选择器拒绝点击并列出候选项，使用 Snapshot 引用后成功。Playwright 对含多个“登录”子串的 role 查询也报告严格匹配错误，增加 `exact: true` 后成功。两者都能解释歧义。
- **截图**：同视口截图清晰度和布局相当。Playwright 的截图能自然接入既有 E2E 截图矩阵和持续回归；Ego 可从浏览器 Page 直接存 PNG，更适合临时观察。
- **调用和稳定性**：两个匹配流程各用一次脚本执行完成页面操作。Ego Task Space 可跨脚本保留页面，但它依赖本地 Vite/Go 服务持续运行；E2E 结束后服务器关闭，Ego 页面的后续查询因此退出登录。Playwright E2E 负责启动/关闭测试服务并与后端 fixture 同步。

## 结论

这次实际对照没有证明 Ego Lite 在页面识别、截图或耗时上胜过 Playwright。对 Moxton Ranch，Playwright 与当前 E2E fixtures、网络拦截、权限矩阵和截图流程整合更完整，因此继续作为默认 Web 回归与视觉验收工具。Ego Lite 适合已登录浏览器中的一次性探索，但这台机器当前没有独立干净 Profile，且首次安装时默认选中 Chrome 并开始复制浏览器数据。按用户的条件，本轮比较后决定卸载 Ego Lite。

首次设置复制流程已开始，所以浏览器数据可能仍保存在 Ego Lite 本地用户目录中。卸载应用不一定会删除这个目录；若标准卸载保留该目录，将在结果中明确报告其路径和状态。原始 Chrome 配置未被本次操作修改。
