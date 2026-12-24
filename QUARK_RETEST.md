# 夸克源复测报告（暂停版，2026-12-25）

> 状态：**暂停中**。按上级指令停止逐个新开站点域名（避免触发权限卡），本文只用
> 2026-12-10 旧实测 + 本轮已完成的上海服务器复测结果写成；未测完的项全部标
> 「待复测」，不作死链定论。等通知再继续。
> 本轮未改 App 代码。

## 结论先说（已测部分）

- **巨量 `api.juliang.live` 在上海国内 IP 上全通**：分类 72 类、搜《仙逆》total 13
  精确命中、详情有直链、播放清单 200、首分片 200/206 活。旧结论「本机 CDN 403」
  是 kun 出口被拦，国内 IP 不拦。分辨率待 ffprobe（暂停，未测）。deadman2 已内置
  为「自营」，保留无疑。
- 上海复测 108 个 CMS 目标（旧 61 站 + 巨量 + 本轮配置里新出现的 type0/1 站点
  去重后新增 46 个 api 地址）：**27 个全链路活**（搜索精确/分类/详情/清单/首分片），
  其中旧 61 站活 13 个、巨量活 1 个、新出现站点活 13 个（多为已活站的同后端变体
  地址，如 `?ac=list`、`at/json`、`from/...` 后缀）。
- **没有验到真 4K**：已拿到 master 清单分辨率的最高 1920x960（最大资源，但搜索
  无效，见下），其余 1280x544 / 1080x608 / 864x486；名为「星光4K」的站实测
  master 只有 1080x608。无 master 的活站（虎牙/百度/红牛/光速/爱奇艺/巨量等）
  分辨率待 ffprobe，未测前不称画质。
- 配置地址 47 个（旧清单脚本实为 47 条，旧报告记 46）：上海拉到并可解析的单仓
  22 个、多仓 3 个；其中真正含 deadman2 能用的 type0/1 CMS 站的只有 8 个配置
  （见第三节），其余单仓全是 type3 spider 站，deadman2 跑不了，填了也只有
  lives 直播部分可能有用。
- 直播 APK 本地没有存档（见第六节），直播源改从配置 lives 实测：27 条去重，
  列表能拉到的 19 条，首批频道样本有活流的见第六节。
- **上海服务器 DNS 对一批域名回污染 IP**（如 ffzy5.tv、bfzyapi.com、cj.lziapi.com
  解析到 Facebook 段地址，连接 Network unreachable）。这批站在上海测出的
  「连不上」**不能定死**，暂停前本地 curl 抽查 6 个（ffzy5.tv、bfzyapi.com、
  cj.lziapi.com、api.ukuapi.com、caiji.dyttzyapi.com、subocaiji.com）的
  `ac=list` 全回 200/301，证明是上海 DNS 问题。相关站点全部标「待复测」。

## 一、旧实测数据复用与缺项

复用来源：

- `~/workspace/quark-docs/REPORT.md` + `cms_all.json`（61 站）、`cms_new.json`
  （25 个新 host，报告记 27 含巨量等）、`fetch_configs.py`（47 个配置地址）、
  `cfg_*.bin`（36 个旧配置原文）；
- `~/workspace/quark-src/REPORT.md`（夸克分享 356f84ae1ef0 清单、直播 APK 清单）；
- `~/memory/2026-12-10.md`（46 配置拉到 36、61 站、27 新站、无真 4K、巨量本机 403）。

旧结论要点：无优于如意 1080P 的 CMS、无真 4K；验出分辨率仅爱奇艺 www 镜像
1920x816、魔都 1280x544；电影天堂/无尽/U酷/非凡镜像 API 通但本机探活 403。

找不到/缺的项：

- **直播 4 个 APK 本地无存档**：夸克里是畅映TV（49,994,079 B）、超级直播
  （4,171,498 B）、千寻（7,802,273 B）、悠悠（14,441,124 B），当时夸克匿名
  下不到本体，本地只有清流/可可等其他包。无法提取其内置直播源，待用户提供
  APK 或登录夸克转存后再拆。
- 旧报告未追的多仓二级配置（约 50 个）本轮仍未展开（暂停）。
- 各站 type0/1 标注旧数据只有 host 清单无站名，本轮站名/type 取自本轮拉到的
  配置 sites；旧 61 站中本轮配置里没出现的，站名按旧报告/域名写，type 按
  JSON CMS 记 type1（待复测时以配置原文为准）。

## 二、复测方法（本轮已完成部分）

- 上海服务器（124.221.11.85，国内 IP）跑脚本：47 个配置逐个拉取解析
  （sites type 计数、lives、multi urls）；CMS 目标逐个测
  `ac=list` 分类、`ac=videolist&wd=仙逆` 搜索、详情 `vod_play_url`、
  m3u8 清单（master 取最高 RESOLUTION 变体）、首分片 Range 拉取。
- 本地 kun 出口交叉复测只跑了一部分即暂停，且本地 python 出口对多数站回 403，
  结果不作定论；仅两点可用：①curl 抽查 6 个上海 DNS 污染域名本地全通（上文）；
  ②`cj.rycjapi.com`（如意采集）本地全链路活、master 1080x608——它在上海
  因 DNS 污染连不上，两边互补。
- 分辨率 ffprobe 未做（暂停）；有 master RESOLUTION 的以清单声明记，
  无 master 的标待测。

## 三、TVBox 配置地址复测（47 个，上海）

### 可直接填入 deadman2 且含 type0/1 CMS 站（8 个）

| 配置 | URL | sites | type0/1 站 | lives |
|---|---|---|---|---|
| OK线路 m.json | https://raw.liucn.cc/box/m.json | 234 | 15（type1） | 1 |
| host11（同上镜像） | https://cdn.jsdelivr.net/gh/liu673cn/box@main/m.json | 234 | 15（type1） | 1 |
| 神秘/潇洒 jsm.json | https://g.33445500.xyz/https://raw.githubusercontent.com/qist/tvbox/refs/heads/master/jsm.json | 154 | 17（type1×16+type0×1） | 4 |
| v3_config | http://47.96.82.41:5188/config.json | 24 | 22（type1） | 3 |
| 1771245847 tvbox | https://gh-proxy.com/https://raw.githubusercontent.com/1771245847/TvBox/master/tvbox.json | 16 | 9（type1） | 1 |
| 荐片 0821 | https://tv.203511.xyz/0821.json | 36 | 5（type1×3+type0×2） | 4 |
| vip1 | https://700sjro44343.vicp.fun/vip/vip/tv.json | 37 | 3（type1） | 3 |
| 二月红 / 茄子 | https://700sjro44343.vicp.fun/eggp/0211/tv.json ； https://700sjro44343.vicp.fun/eggp/qzku/tv.json | 34 / 33 | 各 1（type1，非凡 ffzy5） | 各 3 |

注：OK 与 host11 内容相同，填一个即可；神秘密/荐片含 type0 XML 站，deadman2
TVBoxConfig 已支持 type0/1。

### 能拉到但全是 type3 spider 站（deadman2 用不了 CMS 部分，14 个）

饭太硬 fty（https://qist.wyfc.qzz.io/fty.json，49 站全 type3，lives 5）、
fish（https://6800.kstore.vip/fish.json，101 全 type3；旧测 401，现已通）、
wex/newwex 的 space+vip 共 4 条（各 99 全 type3，lives 2）、
潇洒 xiaosa 两条（各 112 全 type3）、嗷呜 aowu（88 全 type3，lives 6）、
小盒子 xiaohezi（54 全 type3，lives 1）、neizhiyuan（90 全 type3）、
影视仓官 my8（2 全 type3）、影视仓 55316（117 全 type3）。
这些配置填进软件只能用 lives 直播，点播站全部不支持，建议不填或只取 lives。

### 多仓（urls 清单，3 个）

duocang1 http://xycm666.top/tvbox/CK（13 条）、duocang2 https://thcy8.cn/tvbox/CK
（13 条）、dc.txt http://raw.liucn.cc/box/dc.txt（48 条）。二级配置未展开，待复测。

### 拉到 200 但解析不了（11 个，待复测）

uuccc、js_fj_zz（in.bmp 图片隐写类）、cainisi、iyouhun、xiaohezi_4k、sss、
shiguang、niu2 三条、fty_333。多为 HTML 落地页/加密/图片隐写，deadman2 现有
TVBoxConfig 解析不了；是否值得加解密解析待定，暂停未深挖。

### 上海拉不到（11 个，待复测，不定死）

yingshicang（.com 两条）、baohe、bantang（半糖仙人）、hezimi（盒子迷）、
tvboxmuti、fty 的 .net/.cc/.art/.cf 四条、junge（500）。与旧测基本一致
（旧测拉不到的 10 个大体相同），但上海 DNS 污染因素未排除，待换出口复测。

## 四、CMS 站点复测结果

### 全链路活（上海，搜索精确命中《仙逆》+ 分类 + 详情 + 清单 + 首分片）

| 站点 | type | api | 分类数 | 画质（master 声明/旧测） | 备注 |
|---|---|---|---|---|---|
| 巨量/自营 | 1 | https://api.juliang.live/api/provide/vod | 72 | 待 ffprobe | **国内 IP 全通**，旧本机 403 已推翻；deadman2 已内置 |
| 魔都 www | 1 | https://www.mdzyapi.com/api.php/provide/vod/ | 42 | 1280x544 | deadman2 已内置（同址） |
| 魔都 caiji | 1 | https://caiji.moduapi.cc/api.php/provide/vod/ | 42 | 1280x544 | 与 www 同后端同文件，镜像 |
| 电影天堂 api.dyttcj | 1 | https://api.dyttcj.com/api.php/provide/vod | 32 | 1080x608 | deadman2 内置的是 caiji.dyttzyapi.com（上海 DNS 污染待复测，本地 ac=list 通）；dyttcj 是已验活的镜像，可作备用址 |
| 豪华/火狐 hhzyapi | 1 | https://hhzyapi.com/api.php/provide/vod | 48 | 待 ffprobe | deadman2 已内置「豪华」 |
| 360资源 360zy.com | 1 | https://360zy.com/api.php/provide/vod | 51 | 1280x544 | deadman2 内置 360zyzz.com（未在本轮目标内，待复测）；360zy.com 已验活 |
| 爱奇艺 www 镜像 | 1 | https://www.iqiyizyapi.com/api.php/provide/vod/ | 43 | 旧测 1920x816（1080P） | 本轮活；deadman2 未内置，**新增保留候选** |
| 虎牙 huyaapi | 1 | https://www.huyaapi.com/api.php/provide/vod/ | 44 | 待 ffprobe（播放域名带 1080p 字样不作数） | **新增保留候选** |
| 百度 apibdzy | 1 | https://api.apibdzy.com/api.php/provide/vod | 54 | 待 ffprobe | **新增保留候选** |
| 红牛 hongniuzy2 | 1 | https://www.hongniuzy2.com/api.php/provide/vod/ | 44 | 待 ffprobe | 与虎牙/光速分片数同为 515，疑同后端族，三选一 |
| 光速 guangsuapi | 1 | http://api.guangsuapi.com/api.php/provide/vod/ | 44 | 待 ffprobe | 同上 |
| 非凡 ffzy.tv | 1 | http://ffzy.tv/api.php/provide/vod/ | 31 | 1080x608 | 非凡镜像已验活；ffzy5.tv 上海 DNS 污染待复测（本地通） |
| 量子 lzzyapi（新出现） | 1 | https://lzzyapi.com/api.php/provide/vod/ | 40 | 1080x608 | **新增保留候选**；旧量子 cj.lziapi.com 上海 DNS 污染待复测 |
| 星光 xkykmovie（新出现） | 1 | https://xkykmovie.com/api/maccms | 4 | 1080x608（名含 4K，实测不是） | 播放文件与非凡同一文件，疑非凡马甲，保留价值低 |
| 如意 cj.rycjapi | 1 | https://cj.rycjapi.com/api.php/provide/vod/ | 待补 | 1080x608（本地 master） | 上海 DNS 污染、本地全链路活；deadman2 未内置，**新增保留候选** |

另：最大 zuida.xyz / api.zuidapi.com、无尽 api.wujinapi.com 清单与首分片活，
但**搜索忽略关键词**（搜《仙逆》total 12 万+、首条不是仙逆），手动选路线靠搜索
找片用不了；最大 master 1920x960、无尽样本为竖屏 720x1280。结论：不接搜索
路线；若以后做分类浏览可再议。无尽 .me/.net 搜索回 403（Cloudflare），同删。

### 明确删除（已测实锤）

- 暂不支持搜索（分类通、搜索回纯文本）：tyyszy.com、api.niuniuzy.me、
  yayazy2.com、tyyszyapi.com、sdzyapi.com、cj.yayazy.net、api.okzyw.net。
  手动选路线必须能搜，删。
- 搜索/分类回 HTML 非 JSON：www.feisuzyapi.com、wolongzyw.com、mozhuazy.com、
  json.heimuer.xyz（旧测 403，现回 HTML，仍不可用）。
- oknnews.com 403 Cloudflare、vs.okcdn100.top 404：删（与旧测一致）。
- 154.219.117.232:9981（影视仓官/jacloudapi）：搜索忽略关键词、播放地址是
  网页链接非 m3u8：删（与旧测一致）。
- mv.wogg.link（新出现，明星 MV）：401 Forbidden，且非影视点播：删。

### 待复测（上海 DNS 污染/连接失败，不能定死）

ffzy5.tv、ffzy1.tv、suoniapi.com、suonizy.com、lzizy1.com、49zy1.com、
caiji.qhzyapi.com、kekezy1.com、app.bfzyapi.com、bfzyapi.com、by.bfzyapi.com、
apibfzy.com（清单失败）、cj.lziapi.com、cj.ffzyapi.com、caiji.dyttzyapi.com
（deadman2 内置电影天堂，本地 ac=list 通）、api.ukuapi.com、api.ukuapi88.com
（deadman2 内置 U酷，搜索通但清单 502，待复测）、jszyapi.com、
zy.jinchancaiji.com、6.qqqtv.top、caiji.kuaichezy.org、collect.wolongzy.cc、
huawei8.live、api.wwzy.tv、c.小胡.icu（中文域名编码问题，脚本 bug 非站点问题）、
pg.fenwe078.cf、okzyw9.com、caiji.maotaizy.cc、api.wuxianzy.net、yjzy.me、
dbzy.tv、api.xinlangapi.com（deadman2 内置新浪，上海超时）、subocaiji.com
（deadman2 内置速播，本地 ac=list 通）、taopianapi.com（搜索通、清单失败）。
其中暴风/量子/非凡/U酷/速播/新浪等是 deadman2 已内置或旧测可用站，
**复测前不要删**。

## 五、结论清单（接进 deadman2 手动选路线）

### 保留（已验活，建议接/已接）

已在 deadman2 内置且本轮验活：巨量（自营）、魔都 www、豪华 hhzyapi。
已内置待复测确认：电影天堂 caiji.dyttzyapi.com（备用址 api.dyttcj.com 已验活）、
360（360zyzz.com 待测，360zy.com 已验活）、U酷 api.ukuapi88.com（清单 502 待测）、
新浪、速播、ikun/jinying/youzhi（不在夸克 61 站内，本轮未测）。

新增保留候选（type1，手动选路线可加）：

1. 爱奇艺 www 镜像 https://www.iqiyizyapi.com/api.php/provide/vod/（1080P 旧测+本轮活）
2. 如意 https://cj.rycjapi.com/api.php/provide/vod/（本地活，1080x608 master）
3. 虎牙 https://www.huyaapi.com/api.php/provide/vod/（画质待 ffprobe）
4. 百度 https://api.apibdzy.com/api.php/provide/vod（画质待 ffprobe）
5. 量子 https://lzzyapi.com/api.php/provide/vod/（1080x608）
6. 非凡 http://ffzy.tv/api.php/provide/vod/（1080x608）
7. 红牛/光速二选一：https://www.hongniuzy2.com/api.php/provide/vod/ 或
   http://api.guangsuapi.com/api.php/provide/vod/（画质待 ffprobe，疑与虎牙同族，
   接前先比对播放文件是否同源，避免重复入口）

### 删除

第四节「明确删除」全部 + 最大/无尽（搜索无效）+ 星光 xkykmovie（非凡马甲、
名不副实）+ 魔都 caiji 镜像（与 www 重复，留 www）。

### 待复测后再定

第四节「待复测」全部（约 35 个 api 地址），及全部活站的 ffprobe 分辨率、
多仓二级配置、解析不了的 11 个配置、上海拉不到的 11 个配置。

## 六、直播

- 直播 APK：本地无畅映TV/超级直播/千寻/悠悠存档（已查 quark-check、downloads、
  user/files，只有清流/可可/dbplay/囧次元/3.0.apk），其内置直播源**未提取，
  待用户提供 APK**。
- 配置 lives 实测（上海，27 条去重）：列表 200 的 19 条；频道样本只试了每表
  前 3 条 URL，样本全死不等于整表死，结论只作参考：
  - 样本有活流：TvLive https://live.zbds.top/tv/iptv4.txt（426 频道行，
    样本 3/3 活，206）、Kimentanm iptv.m3u（122 频道，样本 2/3 活，
    ghproxy.net 与 down.nigx.cn 两镜像同内容）、24live
    https://urlzf.zone.id/iptv-api/output/user_result.m3u（930 频道，
    样本 1/3 活且为真流 206 大字节）、电视狗 https://zb.7778.uk
    （473 频道，样本 1/3 活）、YY轮播/中文/zbds m3u/cntv 各样本 1/3 活。
  - 列表活但前 3 样本全死（待抽更多频道复测）：虎牙一起看、斗鱼一起看、
    B站直播（sub.ottiptv.cc 三表）、综合直播 193.123.86.190、平台直播
    118.89.172.248、电视狗 starlink.m3u、epg.pw、xhztv live.txt
    （2423 频道行，样本连接失败）、Supprise live.txt（样本 1 条 206 小字节，
    疑清单跳转）。
  - 列表拉不到（待复测）：肥猫 tvzb.txt、superiptv（127.0.0.1 本机地址，
    直接删）、Guovin result.m3u（jsdelivr，上海失败）、港澳台两条、
    cqshushu 两条 php、MTV.txt。
- 建议接进 deadman2 的直播源（已验列表+样本活）：zbds iptv4.txt、
  Kimentanm iptv.m3u、24live user_result.m3u；其余待复测抽样后再定。

## 七、暂停点与待复测清单

1. 约 35 个上海 DNS 污染/连接失败 CMS 换出口（本地 curl 路线或手机真机）复测
   搜索/分类/清单/首分片，含 deadman2 已内置的电影天堂/U酷/新浪/速播。
2. 全部活站 ffprobe 分辨率（尤其巨量、虎牙、百度、红牛/光速、豪华）。
3. 多仓二级配置展开；11 个解析不了 + 11 个拉不到的配置换出口复测。
4. 直播表扩大频道抽样；直播 APK 待用户提供后拆内置源。
5. 红牛/光速/虎牙/豪华是否同后端比对（播放文件 hash/路径），去重后再接。
