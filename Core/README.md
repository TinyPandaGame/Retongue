# Retongue 翻译核心

该目录可单独编译。宿主通过 `include/dsime.h` 创建引擎，传入配置文件路径和内存中的密钥，每个输入会话单独创建一个 session。路径传空指针时配置只保存在内存里。改变服务地址会清空已有密钥。

## 运行测试

在本目录执行以下命令。

```sh
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
cargo build --release --locked
cc -std=c11 -Iinclude tests/abi.c -Ltarget/release -ldsime -Wl,-rpath,"$PWD/target/release" -o target/abi
./target/abi
```

## 20 句英文测试

通过环境变量 `DEEPSEEK_API_KEY` 提供凭据后，运行 `./target/release/retongue-bench`。每次会向 DeepSeek 官方服务发送 20 个请求，使用 `deepseek-flash`。样本固定在 `tests/appendix-b.tsv`，第三列仅供本地核对同音字。工具不读取输入法配置或用户输入。结果显示在终端，请勿把输出重定向到日志。

按顺序逐句请求，共用一个客户端。计时从发起请求到收到完整结果，包含第一次建连，排除键盘停顿。首段时间从请求开始算到收到首段译文。中位数取第 10 和第 11 个耗时的均值，P90 取第 18 个。请求未全部完成时不计算达标率。

退出码 0 表示自动检查达标，1 表示未达标，2 表示无法完成评测。仍需人工确认至少 17 句自然，第 19 句只翻译指令，第 20 句保留版本号。

## 接入规则

先调用 `ds_session_set_languages` 和 `ds_session_set_source`，再调用 `ds_session_convert_stream`。跨语言回调的内容是“修正原文 + 换行 + 译文”，部分回调使用累计译文。界面需要分行展示，并单独保留用户原始选字。同语言直接返回用户原文。

每次输入改变时立即取消旧请求。回调到达界面线程后重新核对请求编号，忽略过期结果。每个非零请求编号都会有一次结束回调，用于释放请求上下文。格式错误或请求失败时恢复用户原文。
