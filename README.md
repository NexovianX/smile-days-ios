![Smile Days](docs/banner.svg)

# 微笑倒数 · Smile Days

选择任意日期，就能为考试、旅行、生日等重要日子设置倒计时，也能记录纪念日、习惯养成或正畸已经过了多少天。为每个日子添加照片，沿着时间轴回看每一次变化。

**iOS 17+**　·　**SwiftUI**　·　**WidgetKit**　·　**PhotoKit**

[使用与数据说明](docs/guide.md) · [编译和签名](docs/build.md) · [自动构建](.github/workflows/build.yml)

## 从第一次记录开始

1. 点「开始记录戴牙套的日子」，填写名称和起始日。当天计为第 0 天，跨过本地午夜后按自然日计数。
2. 点首页天数卡片，进入详情添加照片。保存前可以逐张核对拍摄日期，也可以单独设置固定封面。
3. 在「复诊节点」点开照片，或点标题进入相册，在「全部」和「时间轴」之间切换。

| 场景 | 可以做什么 |
| --- | --- |
| 每天看进度 | 在主屏幕添加小号或中号小组件，查看标题、天数和起始日 |
| 回看变化 | 按日期倒序浏览照片，查看拍照当天距离起始日的天数 |
| 整理相片 | 修改照片日期、选择封面，将记录导出到系统「牙套复诊」相簿 |

## 在 Mac 上运行

安装 Xcode 和 XcodeGen 后，在仓库根目录执行以下命令。

```sh
xcodegen generate
open SmileDays.xcodeproj
```

选择 **SmileDays** 方案。真机运行时，主应用和小组件需要使用同一开发团队，并配置共享的 App Group。详细步骤见[构建指南](docs/build.md)。

## 项目结构

| 入口 | 职责 |
| --- | --- |
| [App/SmileDaysApp.swift](App/SmileDaysApp.swift) | 首页、日子编辑、首次恢复 |
| [App/PhotoAlbum.swift](App/PhotoAlbum.swift) | 相册、时间轴、照片文件与日期处理 |
| [App/VisitExportButton.swift](App/VisitExportButton.swift) | 系统相簿授权、导出和时间校正入口 |
| [Shared/SmileEvent.swift](Shared/SmileEvent.swift) | 日期模型、中文日期格式与共享存储 |
| [Widget/](Widget/) | 小组件布局、占位内容与刷新时间表 |
| [Tests/](Tests/) | 自然日边界、中文日期和数据读写测试 |
| [project.yml](project.yml) | XcodeGen 工程配置、权限与目标依赖 |

## 数据与隐私

首次安装从空白记录开始。照片保存在应用本地，导出到系统相簿需要用户授权。卸载或换机前，请先查阅[数据保存和迁移说明](docs/guide.md#数据保存和迁移)。
