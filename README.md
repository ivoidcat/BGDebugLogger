# BGDebugLogger

零依赖的 iOS 远程调试日志工具。复制两个文件到项目即可使用，DEBUG 模式自动启动 HTTP 服务，通过 `curl` 远程读取日志。

## 特性

- `DLog(fmt, ...)` 宏替代 `NSLog`，同时输出到 Xcode 控制台和内存缓冲
- `+load` 自动启动，无需手动初始化
- 内置 HTTP 服务（端口 8765），支持远程读取日志
- Bonjour 服务广播，局域网自动发现
- `#if DEBUG` 包裹，Release 模式零开销
- 支持按关键词过滤、增量读取
- 零依赖，纯 POSIX socket 实现

## 集成

把 `BGDebugLogger.h` 和 `BGDebugLogger.m` 复制到项目中即可。

## 使用

```objc
#import "BGDebugLogger.h"

DLog(@"[网络] 请求成功: %@", url);
DLog(@"[UI] 按钮点击: %@", buttonName);
```

## 读取日志

### 方式一：USB（推荐）

```bash
# 端口转发（手机 USB 连 Mac）
iproxy 8765 8765

# 读取日志
curl http://localhost:8765/logs
```

### 方式二：WiFi

启动时 Xcode 控制台会打印：
```
[BGDebugLogger] http://192.168.x.x:8765/logs
```

直接 `curl http://192.168.x.x:8765/logs`

## API

| 路径 | 说明 |
|------|------|
| `/logs` | 返回所有日志 |
| `/logs?since=N` | 返回第 N 条之后的日志 |
| `/logs?filter=关键词` | 按关键词过滤（不区分大小写） |
| `/logs?since=10&filter=网络` | 组合使用 |
| `/clear` | 清空日志缓冲 |

## 配置

日志缓冲默认最多 1000 条，HTTP 端口 8765。如需修改，直接改 `BGDebugLogger.m` 中的常量。

## License

MIT
