# 编译和签名

[返回首页](../README.md) · [工程定义](../project.yml) · [构建流程](../.github/workflows/build.yml)

## 准备工程

在 Mac 上安装带 iOS 17 或更新 SDK 的 Xcode。若已安装 Homebrew，可用以下命令生成工程。

```sh
brew install xcodegen
xcodegen generate
open SmileDays.xcodeproj
```

工程由 project.yml 生成。需要长期保留的构建设置应写入该文件，重新生成后再检查两个目标的签名。

## 真机配置

1. 在 Xcode 中为 SmileDays 和 SmileDaysWidget 选择同一开发团队。使用自己有权签名的两个 Bundle ID，扩展标识符以主应用标识符加点开头。
2. 在两个目标启用 App Groups。将 [主应用权限](../App/SmileDays.entitlements)、[小组件权限](../Widget/SmileDaysWidget.entitlements)和[共享存储](../Shared/SmileEvent.swift)中的示例组名替换为同一已授权组名。
3. 选择 SmileDays 方案和目标 iPhone，运行应用。新建一个示例日子，添加一张测试图，再在桌面添加小组件核对日期。小组件实际刷新时机由系统决定。

如果桌面只出现占位内容，检查签名是否保留扩展，以及两个目标能否访问相同的 App Group。

## 验证与打包

在仓库根目录运行日期测试，测试仅使用示例数据。

```sh
swiftc Shared/SmileEvent.swift Tests/main.swift -o /tmp/smile-days-tests
TZ=UTC /tmp/smile-days-tests
TZ=America/Los_Angeles /tmp/smile-days-tests
```

GitHub Actions 在推送、拉取请求或手动运行时执行测试，生成工程，编译主应用和小组件，再检查扩展与打包内容。进入成功的运行记录，在 Artifacts 下载 **SmileDays-unsigned**。解压得到的 IPA 需要签名才能安装到 iPhone。

## 提交前检查

用 `git diff --cached --stat` 核对文件，避免提交个人相片、签名材料、设备日志、恢复目录或含个人设置的工程文件。报告问题时请使用虚构日期和示例图片。
