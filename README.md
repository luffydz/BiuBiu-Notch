# BiuBiu Notch · 刘海挂件

一个常驻 MacBook 刘海的挂件：鼠标移到刘海上自动展开，移开自动收起。默认是音乐页（正在播放、歌词、播放控制），双指左右滑动切换任务 / 音乐 / 剪贴板。

免费开源，代码在 https://github.com/luffydz/BiuBiu-Notch

收起时是一小块纯黑的“加宽刘海”：比物理刘海每侧宽 8pt，顶部与屏幕边缘相接处
做成向外扩张的圆角，看起来像刘海自然延伸出来的一块。

鼠标移上去，它会用约 0.5 秒的平滑动画（easeOut，不回弹）生长成 460×350 的大卡片，上沿与屏幕顶边齐平，
刘海被包在卡片内部；鼠标移开 0.45 秒后收回。收起时窗口让鼠标事件穿透，不会挡住菜单栏。

## 界面预览

<p align="center">
  <img src="docs/images/desktop.png" alt="BiuBiu Notch 收起态在 Mac 桌面上的效果" width="900">
</p>

> 桌面效果图为收起态，使用合成壁纸与演示数据，不是真实屏幕截图。

收起态：

<p align="center">
  <img src="docs/images/collapsed.png" alt="BiuBiu Notch 收起态" width="380">
</p>

### 音乐页

<p align="center">
  <img src="docs/images/music.png" alt="BiuBiu Notch 音乐页" width="720">
</p>

### 任务页

<p align="center">
  <img src="docs/images/tasks.png" alt="BiuBiu Notch 任务页" width="720">
</p>

### 剪贴板页

<p align="center">
  <img src="docs/images/clipboard.png" alt="BiuBiu Notch 剪贴板页" width="720">
</p>

> 截图使用演示数据，不包含真实歌曲或剪贴板内容。

## 安装

### 从 GitHub Release 下载

1. 打开 [Releases](https://github.com/luffydz/BiuBiu-Notch/releases/latest)。
2. 下载 `BiuBiu.Notch.1.0.dmg`。
3. 双击打开 DMG。
4. 把 `BiuBiu Notch.app` 拖到 `Applications` 文件夹。
5. 推出 DMG，从“应用程序”启动。

系统要求：

- macOS 14.0 或更新
- Apple Silicon / Intel 通用二进制

> 当前版本是 ad-hoc 签名、未做 Apple 公证。首次打开可能被 macOS 拦截，按下面的步骤处理即可。

### 首次打开被拦截怎么办

1. 在 Finder 里右键 App → **打开** → 再点 **打开**。
2. 如果提示“无法验证开发者”：系统设置 → 隐私与安全性 → **仍要打开**。
3. 如果仍然不行，在终端执行：

```bash
xattr -dr com.apple.quarantine "/Applications/BiuBiu Notch.app"
```

以上操作只需要做一次。

### 从源码构建

需要 Xcode Command Line Tools。

```bash
./build.sh
```

产物：`build/BiuBiu Notch.app`（通用二进制，Intel 与 Apple Silicon 都能跑）。

## 使用说明

### 打开与收起

| 操作 | 效果 |
|---|---|
| 鼠标移到刘海 / 顶部胶囊 | 展开面板 |
| 鼠标移开 | 按设置延迟自动收起（默认 0.45 秒） |
| `⌥⌘T` | 全局快捷键，随时展开 / 收起 |
| `⎋` | 收起面板 |
| 菜单栏 checklist 图标 | 显示 / 收起、设置、退出 |

App 是菜单栏工具，不显示 Dock 图标。启动后请看屏幕右上角的 checklist 图标。

没有刘海的外接显示器上，会退化成屏幕顶部中央的黑色小胶囊，交互相同。

### 三个页面

双指左右滑动循环切换 **任务 / 音乐 / 剪贴板**。顶部小圆点指示当前页；默认打开哪一页可以在设置里改。

#### 任务

- 在输入框输入内容后按回车添加。
- 点任务前的圆圈勾选 / 取消勾选。
- 已完成任务会排到列表最下面，最新完成的在最底部。
- 悬停任务行，右侧出现 ×，点击删除；也可以右键打开菜单删除。
- 已完成任务仍可用右键菜单改回未完成。

#### 音乐

- 显示系统“正在播放”的封面、标题、歌手、歌词和频谱。
- 支持播放 / 暂停、上一首、下一首。
- 歌词与封面会从网易云、QQ 音乐、LRCLIB 获取，并按歌曲缓存到本地。
- 播放器需要向系统上报 Now Playing 信息；部分客户端不上报时，界面会显示“信息不可用”而不是假装没有播放。
- 没有网络时仍可显示本机正在播放的曲目，歌词可能为空。

#### 剪贴板

- 只记录**纯文字**，默认最多 40 条；重复内容会自动提到第一条。
- 点击条目把文字写回系统剪贴板，之后自己按 `⌘V` 粘贴。
- 点条目右侧 × 删除单条；点右上「清空」清空全部记录。
- 密码管理器复制的内容带 `org.nspasteboard.ConcealedType` 标记，一律不记录。
- 图片、文件、富文本不收；单条超过 20000 字符（整篇文章、base64 之类）跳过。
- 保留条数和自动清理时间可以在设置里改。

### 设置

点菜单栏 checklist 图标 → **设置…**，可以调整：

- **开机自动运行**：需要先把 App 放进 `/Applications`。
- **启动时默认页**：任务 / 音乐 / 剪贴板。
- **鼠标移开后自动收起**：0.2 秒 / 0.45 秒 / 0.8 秒 / 不自动收起。
- **剪贴板最多保留**：20 / 40 / 100 条。
- **剪贴板自动清理**：永久保留 / 超过 1 天 / 超过 7 天。

## 数据与隐私

| 文件 | 内容 |
|---|---|
| `~/Library/Application Support/QuickTasks/tasks.json` | 任务 |
| `~/Library/Application Support/QuickTasks/clipboard.json` | 剪贴板历史 |
| `~/Library/Application Support/QuickTasks/lyrics/` | 歌词与封面缓存 |

任务、剪贴板和缓存都只存在本机。歌词 / 封面会请求网易云、QQ 音乐、LRCLIB 的公开接口，不会上传任务或剪贴板内容。

## 常见问题

### 启动后没有 Dock 图标？

正常。它是菜单栏工具，不会出现在 Dock；请看屏幕右上角的 checklist 图标。

### 菜单栏图标找不到？

先检查 macOS 菜单栏是否被 Thaw、Bartender、Ice 等菜单栏管理工具收进了隐藏区。把 BiuBiu Notch 在那些工具里设为可见即可。

### 首次打开提示“无法验证开发者”？

这是未公证 App 的正常拦截。右键 App → 打开 → 再点打开；或者在系统设置 → 隐私与安全性里选择“仍要打开”。

### 音乐信息不显示 / 显示“信息不可用”？

通常是播放器没有向系统上报 Now Playing 信息。先确认播放器正在播放，再尝试重启播放器。播放控制使用系统私有 MediaRemote 接口，macOS 大版本更新后可能需要适配。

### 歌词不显示？

可能是没有网络、接口暂时不可用，或者歌曲没有匹配到歌词。网易云 / QQ 音乐 / LRCLIB 都没有结果时，界面会显示无歌词。

### 切全屏 Space 时顶部出现菜单栏 / 红绿灯？

这是 macOS 的全屏 Space 行为，不是本 App 触发的。如果菜单栏一直不消失，优先检查 Thaw、Bartender、Ice 等菜单栏外观工具，退出它们再试。

## 卸载

1. 点菜单栏 checklist 图标 → **退出**。
2. 删除 `/Applications/BiuBiu Notch.app`。
3. 可选：删除 `~/Library/Application Support/QuickTasks/` 清掉任务、剪贴板和歌词缓存。

## 分享给朋友

最方便的是直接发 Release 页面链接：

**https://github.com/luffydz/BiuBiu-Notch/releases/latest**

也可以把 DMG 文件直接发给对方。对方首次打开仍会经过 macOS 的 Gatekeeper 拦截，按上面的“首次打开被拦截怎么办”处理即可。想彻底免掉这些提示，需要 Apple 开发者账号做 Developer ID 签名 + 公证。

## 许可证

MIT 许可，免费使用、修改、分发（含商用），保留版权声明即可。详见 [LICENSE](LICENSE)。
