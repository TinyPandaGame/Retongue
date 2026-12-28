# Retongue 0.0.4 · Windows W0

W0 只验证输入法外壳。固定示例为输入 nihao，按空格显示“你好（测试）”，再按回车确认。没有拼音引擎、候选窗或翻译。Mac 版不受影响。

## 构建和测试

在有 Visual Studio C++ 工具与 Windows SDK 的 x64 Windows 上运行 Windows\build.cmd。输出在 Windows\out，交付文件为 x64\Retongue-0.0.4-win-test-W0-x64.exe。不要分发 TestSetup.exe 或 Instrumented.exe。

- 两个 DLL 共享同一个 CLSID，分别写入两个 COM 注册表视图。安装需一次提权。后台以当前用户权限运行，任务计划程序在登录时启动，每分钟检查一次，已运行时忽略新实例。
- 系统只在有输入焦点且未禁用键盘的普通输入框处理组句。TSF 编辑会话原地更新文字，失焦时只结束原组合范围。DLL 不访问用户文件。未启用安全桌面输入。
- 仅使用本机 ncalrpc。客户端验证服务端用户，服务端校验调用者的 SID 和登录会话。输入状态由调用进程、随机组合标识和顺序号隔离。通信中断时等待上限为 50 毫秒，迟到应答不会回写文档。后台定时清理孤立状态。
- Windows/tests/Install.ps1 只用于全新 Windows Server 测试机。先检查交付版拒装，再用同一安装源码编译的服务器测试版验证注册、输入和卸载。测试后台多一个只报告是否发生请求的事件，正式后台没有该事件。测试宿主使用 Windows TSF 和内存文本存储，主动调用按键回调，不覆盖应用自己的按键分发。
- Linux 上运行 g++ -std=c++17 -Wall -Wextra -Werror Windows/tests/CompositionTest.cpp -o /tmp/w0-unit && /tmp/w0-unit。组句规则只在后台编译。
- 只有设置一次性公开收件证书 W0_DELIVERY_CERT 时，工作流才传回加密内容。公开仓库不上传可执行文件。校验取回文件的 SHA-256 后删除密文和一次性证书。

## 私测

使用 Windows 设置中的「应用 → 已安装的应用」卸载。遇到占用时重启以完成清理。测试版没有签名，可能出现 Windows 安全提示。测试时只用自拟样本，勿输入真实口令。
