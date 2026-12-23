# SugarDive

在 Mac 上用中文或中英混合指令操作前台窗口。默认使用本地规则、单步预览和逐次确认。菜单栏应用只显示文字，不朗读指令。当前是实验版。按压、点击、滚动、拖放和屏幕文字已在隔离的 Lab 窗口各通过 5 轮。计算器的真实按键也已通过。真人语音、其他应用的操作和长时间运行尚未验收。[原始设计](DESIGN.md) · [实验与局限](docs/EVALUATION.md)

## 开始使用

macOS 14+，Apple Silicon。已有本地产物可直接打开 SugarDive.app。源码构建使用 Swift 5.9+ 和 macOS SDK。以下命令都在仓库根目录执行。

```bash
Scripts/swift test -j 2
Scripts/signing-setup   # 只需一次
Scripts/package
SugarDive.app/Contents/MacOS/SugarDive --smoke-test
open SugarDive.app
```

正常 Swift 工具链也可直接运行 `swift test`。本机 CLT 混装旧版私有 PackageDescription 接口，且有两份 SwiftBridging 模块映射。Scripts/swift 在该目录结构下使用 .build 内的公开接口副本、工具链资源链接和 VFS 映射，未改系统文件。若有完整且健康的 Xcode，优先使用其默认工具链。Scripts/package 生成本地调试包及 Lab.app。临时签名每次构建都会变，系统会作废已给的权限。Scripts/signing-setup 在登录钥匙串里建一个本机自签名身份，之后打包自动使用，权限得以保留。首次签名若弹出钥匙串提示，选「始终允许」。也可通过 SIGN_IDENTITY 指定其他身份。Core 与 Inference 可在 Linux 上直接 `swift test`，其余目标由 macOS CI 编译。

1. 在体验模式点右侧「收藏」，或输入「点右边的收藏」。确认前输入「不，左边的」，确认高亮已经切到左边。单说「点收藏」会让你选编号。体验模式没有桌面动作。
2. 选择菜单栏波形图标打开面板。开启输入监听后也可用 ⇧⌥S。用右上角设置页按需授权。切换到「前台窗口」，先用 `open Lab.app` 创建可逆测试窗口，点击原生窗口让它处于前台。把面板移到不遮挡目标的位置。
3. 可尝试「点右上角的收藏」「换左边那个」「下翻半页」「聚焦查找」「输入 hello」「拖到文件夹」。需要界面上有对应标签、已选的来源及可命中目标。输入「网格」可连续选三级区域。数字或「第二个」可选候选，候选只列与指令匹配的目标，并保留原来的动作。同名目标排成一行或一列时可直接说「点第二个播放」。方向词需要目标在该方向上明显分开，否则会询问。英文界面的常用按钮可以直接说中文，例如用「点等于」按 Equals。单说「取消」是停止，「点取消」是点名为取消的按钮。语音里出现「取消」一律按停止处理。指令只在当前窗口生效。
4. 默认手动确认。先看高亮，再核对动作和文本。拒绝或目标过期时重新发指令。结果未知请自行核对，不会重试。多步模式可用「然后」分隔，最多六步，前一步核验通过才继续。可尝试「等待500毫秒然后点右边的收藏」。遇到认证、支付、删除、发送等后果重大的操作请停止并手动处理。
5. 按 Esc、点「停止」、说「停止」或在目标应用接管可打断。全局事件未授权时使用面板停止。声音识别存在延迟，已送往系统的事件可能生效。切换前台应用、锁屏或休眠后需要重新指示。隐藏会终止会话。

## 隐私与依赖

- 辅助功能用于读取目标、检查焦点和执行。没有授权时使用体验模式。输入监听用于全局 Esc、接管和快捷键。屏幕录制只用于 P2/P3/P4/P7 的可选 OCR。拒绝录屏可继续 P0/P1。P8 网格仍需辅助功能检查命中。
- 麦克风按钮开启连续会话，也可以在设置里选择「按住说话」。默认使用系统设备端中文识别，缺语言包时改用打字。关键词选项用转写匹配「小糖」，开启期间持续采音。语音无法代替点击确认。旁人和视频也可能被识别。默认关闭低风险免确认。
- 不保存真实录音、截图、提示或识别结果。设置只在本次运行有效。无模型也可使用。视觉模型只接收基准生成的图片。默认不开机启动。请避免在敏感窗口使用，不能保证所有第三方自绘密码框都能被识别。
- 可选的 Zipformer 使用本地 Python 子进程及标准管道，运行时不联网。需 Python 3.13、pip 和官方模型下载。应用包须和 .build 放在同一目录。安装后在设置勾选双语识别。更换设备后重新开启。

```bash
Scripts/speech-setup
Scripts/speech-bench
```

## 实机检查

```bash
Scripts/device-check      # 加数字可重复多轮，例如 Scripts/device-check 5
```

依次检查权限、AX 按压、坐标点击、滚动、跨窗口拖放、屏幕文字、采集和设备端语音，只操作自己打开的 Lab 窗口和计算器。系统设置和字体册只读取，不点击，已经打开的应用会跳过。运行期间不要碰鼠标键盘，前台变化会让检查停下。缺权限时先弹出请求，最多等约五分钟。结果写入 Runs/check-*.log，失败会注明停在哪一步。日志只含 Lab 窗口的文字、计算器的按钮与读数和固定合成语音的转写，不含其他窗口、真实语音、画面或声音。

## 可选模型

默认关闭。仅连接自己审核过的离线服务，禁用云端路由及正文日志。选择模型后，会把未匹配指令和候选标签交给本机服务。127.0.0.1 只能限制客户端目的地，不能约束服务自身联网。内存紧张时关闭模型和录屏。[配置样例](Fixtures/providers.json) 中的端口和模型名可以在设置页填写，文件本身不会自动加载。

```bash
# 有 Ollama 时在单独终端启动私有模型目录和端口，Ctrl-C 结束
Scripts/serve
# 第一次需要下载权重时在另一终端运行
Scripts/serve pull qwen3.5:0.8b
Scripts/swift run SugarDiveBench probe --all
```

本机已下载这份 0.8B 权重。实测长序列内存增长，暂不建议设为日用。TensorFold、llama.cpp、MLX 等需另行提供兼容 /v1/models 与 /v1/chat/completions 的离线服务。更换后端前先停止旧服务。应用不终止外部进程。

## 回放与实验

```bash
Scripts/swift test -j 2
Scripts/swift run SugarDiveBench probe --all
Scripts/swift run SugarDiveBench replay --suite core --seed 42
Scripts/swift run SugarDiveBench compare --matrix perception --rounds 3
Scripts/swift run SugarDiveBench compare --matrix speech --rounds 3
Scripts/swift run SugarDiveBench compare --matrix actions --rounds 3
Scripts/swift run SugarDiveBench compare --matrix inference --rounds 3
Scripts/swift run SugarDiveBench compare --matrix vision --rounds 3
Scripts/swift run SugarDiveBench compare --matrix frames
Scripts/swift run SugarDiveBench replay --suite core --seed 9167
Scripts/swift run SugarDiveBench report
```

上述 CLI 没有真实执行器。纯回放用模拟快照与提交，语音矩阵 S0 为文字对照，感知矩阵 P0 是已生成的结构化输入。vision 在内存中绘制图片并运行真实 Vision，另加 --image 才会向本机模型发合成图。实际模型建议用下面的资源监测脚本，一次一条路径。若服务不在，模型路径会跳过。结果写入 Runs，report 按运行分组，计时只含决策。脚本在连续黄压、红压或 swap 增长超过 512 MiB 时停止基准，不停止外部服务。

```bash
Scripts/measure compare --matrix inference --only D2 --rounds 3 --provider ollama --port 11439 --model qwen3.5:0.8b
Scripts/measure compare --matrix vision --image --rounds 3
# 生成第 20 个场景对应的三个独立窗口，参数为从 0 开始的编号和布局种子
open -n Lab.app --args 20 42
```

[冻结的时间线与真值](Fixtures/core-v1.jsonl) 由 Fixtures/freeze.py 生成。Swift 场景生成器不接收真值。动作 JSON 采用 [v1 协议](Fixtures/action-v1.schema.json)，还需通过 Swift 上下文校验。模型不得提供系统命令或可信票据。

## 卸载

从菜单栏退出，关闭 Lab，结束自行启动的服务。在系统设置的「隐私与安全性」中撤销授权。运行 `security delete-identity -c "SugarDive Local Signing"` 移除签名身份。移除两个应用包及本仓库的 .build 和 Runs 可清除本项目构建、测试记录及下载权重。不会影响其他 Ollama 模型目录。无需移除系统开发工具。
