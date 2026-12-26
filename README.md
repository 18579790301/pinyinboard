# 拼音键盘 PinyinBoard

自用 iOS 中文输入法：26 键全拼 + **首字母（简拼）输入**，候选实时变动、越用越准；邮箱/电话/地址这类串"输一次就记住，下次一键上屏"。另带一个 Windows 端同步小服务，扫码把词库在手机和电脑之间同步。

- iOS 16.4+，iPhone 12 起
- 纯本地运行，不联网、不采集输入内容（除同步时连你自己电脑的局域网服务）

## 已实现的能力

| 能力 | 说明 |
| --- | --- |
| 26 键全拼 | `nihao` → 你好 |
| **首字母简拼** | `w` → 我的/我们，`wd` → 我的，`nh` → 你好，`jttq` → 今天天气，`nzgsm` → 你在干什么 |
| 混输 | `wdche` → 我的车（前段首字母 + 后段全拼） |
| 越用越准 | 选过的词权重上升；「我的」用多了自然压过「我们」 |
| 接续联想 | 打完「我的」选了「车」，下次打「我的」时「我的车」直接进候选 |
| 生僻字压后 | 词库按全中文语料词频排序，常用字/词优先，稀罕组合靠边 |
| 片段记忆 | 输一次邮箱/电话/地址并回车，下次打前几个字母，完整串出现在候选里一点上屏 |
| 候选长按 | 把任意候选存成常用片段 |
| ★ 面板 | 常用片段管理、清空学习、从剪贴板导入词库 |
| Windows 同步 | 电脑跑 `Syncer/sync_server.py` 出二维码，手机扫码双向合并词库 |
| 语音输入 | App 里「语音输入」页说一句话 → 自动去掉「嗯/呃/那个/就是说/然后呢」和重复片段，整理成简洁句子 → 复制 → 键盘 🎤 一键上屏 |

## 装到 iPhone（用你自己的签名）

仓库已配好 Codemagic 云编译，产出**未签名 IPA**；签名这一步用你自己 Apple ID 做。

1. 从构建产物里下载 `PinyinBoard-unsigned.ipa`
2. Windows 上用 [Sideloadly](https://sideloadly.io/)（或爱思助手）：插上 iPhone，把 ipa 拖进去，填你的 Apple ID，Start
3. 手机上：设置 → 通用 → VPN 与设备管理 → 信任你的开发者证书
4. 打开 App，按「使用说明」页三步开启键盘：
   - 设置 → 通用 → 键盘 → 键盘 → 添加新键盘 → 选「拼音键盘」
   - 点进「拼音键盘」→ 打开「允许完全访问」（同步、剪贴板导入需要）
   - 任意输入框长按地球键切到「拼音键盘」

有效期：免费 Apple ID 装的包 **7 天**过期，重签一次即可（Sideloadly 会记住配置，重签一分钟）；有付费开发者账号（99 美元/年）可以一年一签。

> 说明：本地构建不启用 App Group（免费账号不支持该能力），所以「同步」走的是"复制词库到剪贴板 → 键盘 ★ → 从剪贴板导入"这条稳的路。付费账号可以开 App Group，让键盘直接读到。

## 语音输入怎么用

iOS 的键盘扩展**不允许用麦克风**（系统限制，所有第三方输入法都一样），所以语音走两步：

1. 打开「拼音键盘」App → 底部「语音输入」标签 → 按住/点一下大圆按钮说话 → 松开
2. 识别完成后 App 会自动清洗：删掉语气词（嗯、呃、额、哦…）、删掉口头禅（那个、就是说、然后呢、你知道吧…）、压掉重复（「我我我」「这个事情这个事情」），只留核心意思，可手动改
3. 点「复制并上屏」→ 回到键盘点 🎤 → 整理好的文字直接打进输入框

清洗规则实现在 `Keyboard/Engine/SpeechCleaner.swift`，例如：

- `嗯，那个，我今天下午三点要开会，就是，那个，你帮我准备一下材料。` → `我今天下午三点要开会，你帮我准备一下材料`
- `我我我明天明天去公司，然后然后呢就是把这个方案改一下啊。` → `我明天去公司，就是把这个方案改一下`

## Windows 端词库同步

```powershell
cd Syncer
python sync_server.py      # 或者双击 启动同步服务.bat
```

启动后终端里会打印一个二维码和地址（形如 `http://192.168.1.8:8765/pair?k=ABC123`），手机打开 App → 「同步」→「扫描电脑上的二维码」，扫完两边词库取并集（词频/接续取较大值，片段按文本合并）。

每次启动配对码会重新随机，旧码失效。手机和电脑要在同一个 Wi-Fi 下。

同步服务还会把结果导出到 `Syncer/exports/`：

- `rime_custom_phrase.txt` — 小狼毫/Rime 用户词典格式，电脑上用 Rime 的话直接放进去重部署，词库就跟你手机上一致
- `user_words.txt` — 通用「词 拼音 权重」，可导入搜狗/QQ 拼音
- `snippets.txt` — 常用片段清单
- `latest.json` — 原始快照

> Windows 上的输入法本体还没做（见下）。当前阶段 Windows 端先把 **词库同步** 跑通，让你在电脑上用自己惯用的输入法也能吃到手机上的学习成果。

## 自己编译

```bash
brew install xcodegen
xcodegen generate
open PinyinBoard.xcodeproj
# 选自己的 Team，Run 到真机
```

命令行出未签名 ipa：

```bash
xcodebuild -project PinyinBoard.xcodeproj -scheme PinyinBoard \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -archivePath build/PinyinBoard.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" archive
cd build && mkdir -p Payload && cp -R PinyinBoard.xcarchive/Products/Applications/PinyinBoard.app Payload/ \
  && zip -qry PinyinBoard-unsigned.ipa Payload
```

## 工程结构

```
project.yml                 XcodeGen 工程描述（App + 键盘扩展两个 target）
codemagic.yaml              Codemagic 云编译，产出未签名 IPA
App/                        宿主 App：使用说明、扫码同步
Keyboard/                   键盘扩展
  Engine/Lexicon.swift      词库 + 简拼索引（2MB 字节表常驻，二分检索）
  Engine/Segmenter.swift    音节切分
  Engine/CandidateEngine.swift  候选：全拼 DAG / 简拼 DAG / 混输 / 学习权重 / 片段
  Engine/UserModel.swift    学习模型（词频、接续、片段、持久化）
  Resources/dict.tsv        词库 93,817 条（拼音键 \t 词 \t 词频）
Syncer/sync_server.py       局域网友好同步服务（纯标准库）
_data/build_dict.py         词库构建脚本
_data/engine.py             候选引擎 Python 原型（与 Swift 同算法，用来调参和回归）
```

## 词库怎么来的

`_data/build_dict.py` 把三份开源数据合成一份：

- [mozillazg/pinyin-data](https://github.com/mozillazg/pinyin-data) — 单字多音
- [mozillazg/phrase-pinyin-data](https://github.com/mozillazg/phrase-pinyin-data) — 47k 词语拼音
- [fxsjy/jieba](https://github.com/fxsjy/jieba) 的 `dict.txt` — 348k 词 + 词频

由全部词频反推字频、取前 6500 个常用字过滤生僻词，再补一批高频口语组合（我的/好的/在干嘛/今天天气…），最后每个拼音键最多留 24 个候选。

改完重跑：`python3 _data/build_dict.py`，产物同时覆盖 `Keyboard/Resources/dict.tsv` 和 `Syncer/pinyin_dict.tsv`。
