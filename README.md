# Rime for iOS

iOS 端 Rime 输入法，内置[万象拼音](https://github.com/amzxyz/rime_wanxiang)标准版，通过 WebDAV 与 PC 端同步个人词库。

> 开发中。26 键和竖屏 9 键已按 iOS 27 原生键盘校准，横屏 9 键没有还原原生的中间候选区。自动测试只在模拟器中运行。系统有时会在键盘顶部多留 17pt，扩展无法去除，常见于键盘没有收起就切换 App 之后；在 App 中打开“切换 App 时自动收起键盘”可以避免这种情况。

## 功能

- 拼音 26 键、9 键，以及数字和符号键盘。两种拼音布局共用一份个人词库。输入英文时点按地球键，切换到系统英文键盘。
- 没有输入时，候选栏显示联想词和常用字词。联想词根据个人输入习惯生成。
- WebDAV 双向同步词频和自造词，合并由 librime 完成，与 PC 端规则一致。
- 剪贴板同步：在 iPhone 与 Windows 之间共用最新复制的一条文字，默认关闭。
- 万象语法模型可下载、导入，并可随时开关。
- 万象设置：
  - 候选：简体、繁体、香港繁体、台湾繁体，表情候选，拼音显示声调，隐藏生僻字（26 键）。
  - 排序：个人词库、上屏后联想、个人上下文调频、语言模型调频（需要先下载模型）。
  - 输入：10 组模糊音、按键纠错、长词补全、简码（9 键）、退格重打时交换前两个候选。
  - 英文（26 键）：单词候选、中文翻译、自动加空格。

系统要求：iOS 26 或更高版本，iPhone。

## 安装

1. 在 [Actions](../../actions/workflows/build.yml) 中打开最近一次成功的“构建 IPA”，下载 `Rime-ipa`。
2. 用 AltStore、SideStore 或 Sideloadly 签名安装。签名时需要保留 App Group 权限，否则键盘读不到同步的词库，App 首页会显示提示。
3. 打开系统设置，进入“通用 → 键盘 → 键盘 → 添加新键盘”，选择 Rime；添加后点按 Rime，打开“允许完全访问”。

免费 Apple ID 的签名有效期为 7 天，到期前需要续签。

## 与 PC 端同步

同步需要一个 WebDAV 服务。[rime-webdav](https://github.com/Sor85/rime-webdav) 提供可自行部署的服务端，以及 Windows 小狼毫的同步程序 `RimeSync.exe`。电脑上使用原版小狼毫即可。

1. 按 rime-webdav 的说明部署服务端。
2. 在电脑上打开 `RimeSync.exe`，填写服务器和账号。程序会立即同步一次，之后每小时自动同步。
3. 在 App 的“WebDAV 同步”中填写相同的服务器和账号，同步目录保持 `Rime/sync`，点按“立即同步”。
4. 在电脑上打开 `RimeSync.exe`，点按“立即同步”，即可取得手机上的词库。

App 在打开时自动同步，只使用键盘打字不会触发。

<details>
<summary>不使用 rime-sync 时的设置（macOS、Linux 或其他 WebDAV 服务）</summary>

PC 端的 Rime 只读写本地文件夹，需要由其他工具把这个文件夹与 WebDAV 保持一致，例如 rclone、网盘客户端，或把 WebDAV 挂载为磁盘。

1. 在 Rime 用户目录的 `installation.yaml` 中设置：

   ```yaml
   installation_id: "my-pc"        # 每台设备必须不同
   sync_dir: "/path/to/Rime/sync"  # 与 WebDAV 保持一致的文件夹
   ```

2. 执行一次“用户资料同步”，确认 `sync_dir` 中出现 `my-pc/wanxiang.userdb.txt`。
3. 在 App 中填写服务器、账号，以及 `sync_dir` 在 WebDAV 上对应的目录。
4. 手机同步后，在 PC 端再执行一次“用户资料同步”。

</details>

同步范围是所有 `*.userdb.txt` 词库快照，包括个人词库、上下文记录、英文词库、手动排序和输入统计。App 的万象设置和 `*.custom.yaml` 等配置文件不同步。App 只写入本机设备 ID 对应的目录，不修改、不删除其他设备的文件。

在“WebDAV 同步”中可以修改本机名称，它与 rime-webdav 网页中的设备名称是同一个，只用于显示。设备 ID 是服务器上的目录名，修改后会新建一个目录。

PC 端需要使用万象标准版（Base）。内置版本为 v18.4.3，用户词库名为 `wanxiang`，手机的 26 键、9 键与 PC 端读写的是同一份词库。增强版（Pro）的词库名为 `zc`，编码也不同，两者的个人词库不能互通。

语法模型不参与同步。PC 端使用简体 LTS 模型时，可在 App 的“语言模型”中下载同一个文件 `wanxiang-lts-zh-hans.gram`，使长句排序与 PC 端接近。

个人上下文记录存放在 `predict.userdb`。librime 只合并本机已有的词库，所以 PC 端要先在万象的选项菜单中开启一次“上下文调频”或“弹出预测”，才会接收手机上的记录。语言模型调频在 PC 端默认关闭，需要在 `wanxiang.custom.yaml` 的 `patch` 下添加 `translator/contextual_suggestions: true` 并重新部署。

## 同步剪贴板

在 App 的“WebDAV 同步”中打开“同步剪贴板”，并在电脑的 `RimeSync.exe` 中打开同名开关。两端使用相同的服务器和同步目录。

- iOS 不允许在后台读取剪贴板，所以手机只在 Rime 键盘弹出期间同步：弹出时先上传新复制的文字，或取回其他设备的最新内容；之后其他设备一复制就能收到，本机复制的文字在约 1 秒内上传。需要打开“允许完全访问”。
- 实时取回需要新版 rime-webdav 服务端。连接旧版本或其他 WebDAV 服务时，每 5 秒检查一次。
- 两边都有新内容时，保留手机上刚复制的文字，并上传到服务器。
- 只同步文字，不超过 256 KB，不保留历史。密码管理器标记为保密的内容不上传。
- 内容以明文保存在同步目录的 `clipboard.txt` 中。使用 HTTP 时，传输也不加密。
- 打开后，键盘会保存服务器账号并直接连接服务器；没有打开时，键盘不联网，也读不到账号。

偶尔没有同步时，可在“WebDAV 同步 → 同步记录”中查看手机每次上传、取回和写入的结果，并与电脑端的“剪贴板记录”对照。记录只有时间、方向和结果，不包含剪贴板内容，关闭同步后删除。

### 短信验证码

收到短信后自动取出验证码，上传到同步目录，电脑可以直接粘贴。iOS 不允许 App 读取短信，所以由系统“快捷指令”的自动化把短信交给 Rime。需要 iOS 27：

1. 安装并打开一次 Rime，在“WebDAV 同步”中打开“同步剪贴板”。
2. 在 iPhone 上下载 [同步短信验证码](https://raw.githubusercontent.com/Sor85/rime-ios/main/Shortcuts/sync-sms-code.shortcut)，打开文件并添加到“快捷指令”。短信包含“码”“碼”或“code”时会自动运行。
3. 在快捷指令中确认自动化已打开、“运行前确认”已关闭，并在隐私设置中允许锁定时运行。

提示找不到 Rime 的动作时，说明侧载工具改写了包名。删除原动作，重新添加 Rime 的“同步短信验证码”，把“短信”设为“快捷指令输入”；也可以用 `scripts/build-shortcut.sh <包名>` 重新生成。

iOS 26 不能导入触发条件，需要在“自动化”中新建“信息”自动化，信息包含“码”，选择“立即运行”，再添加上述动作。

- 只上传验证码，不上传短信正文；没有找到验证码时不上传。验证码与其他剪贴板内容一样，以明文保存在服务器上。
- 手机重启后要先解锁一次，否则读不到服务器账号。
- 自动化偶尔不触发时，可以关闭后重新打开，并检查“信息”的未知发件人筛选。

## 构建

```bash
scripts/build-librime.sh iphoneos iphonesimulator   # 编译 librime，需要 Xcode
scripts/prepare-schema.sh                           # 下载万象、预编译词库、测试引擎
xcodegen generate
```

## 许可

本项目代码采用 [MIT](LICENSE) 协议。内置组件的协议见 [THIRD_PARTY_NOTICES](Resources/THIRD_PARTY_NOTICES.txt)，其中万象拼音采用 CC BY 4.0。
