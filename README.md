# vpsprobe

VPS / 鏈哄満鑺傜偣 / 閭眬浣撴鑴氭湰銆傜函 bash锛屾牳蹇冨姛鑳介浂渚濊禆銆?
## 蹇€熷紑濮?
```bash
# 瀹夎锛堝婧愯嚜鍔ㄥ洖閫€锛?bash <(curl -fsSL https://cdn.jsdelivr.net/gh/NIUMI1/vpsprobe@main/install.sh)

# 鐩存帴璺戯紝涓嶅畨瑁?bash <(curl -fsSL https://cdn.jsdelivr.net/gh/NIUMI1/vpsprobe@main/vpsprobe.sh)
```

## 鐢ㄦ硶

```bash
vpsprobe                       # 蹇€燂細绯荤粺/CPU/纾佺洏/寤惰繜涓㈠寘/TCP寤惰繜/IP/甯﹀
vpsprobe -a                    # 鍏ㄩ噺锛?鍥炵▼璺敱 +娴佸獟浣?+閭欢绔彛 +榛戝悕鍗?vpsprobe --no-net              # 璺宠繃甯﹀娴嬭瘯锛堢渷娴侀噺锛?vpsprobe --ping 30             # 寤惰繜閲囨牱娆℃暟锛堥粯璁?10锛?vpsprobe --long                # 闀挎椂闂翠涪鍖呯洃娴嬶紙60 閲囨牱锛岀湅鏅氶珮宄扮ǔ瀹氭€э級
vpsprobe --mail                # 閭欢绔彛 25/465/587 + PTR + 榛戝悕鍗?vpsprobe --route               # 鍥炵▼璺敱锛圢extTrace锛?vpsprobe --media               # 娴佸獟浣?AI 瑙ｉ攣
vpsprobe --json out.json       # 杈撳嚭 JSON锛屼究浜庢壒閲忓姣?vpsprobe --version
```

## 妫€娴嬮」

| 妯″潡 | 鍐呭 |
|---|---|
| 绯荤粺 | 鍙戣鐗堛€佸唴鏍搞€佹灦鏋勩€佽櫄鎷熷寲銆丆PU 鍨嬪彿/涓婚銆佸唴瀛樸€丼wap銆佺鐩?|
| CPU | sysbench 鍗曟牳/澶氭牳 events/s |
| 纾佺洏 | 椤哄簭璇诲啓 1M銆?K 闅忔満璇诲啓锛圤_DIRECT锛?|
| 寤惰繜 | ICMP min/avg/max/mdev锛堟姈鍔級+ 涓㈠寘鍒嗙骇 |
| TCP | 涓夋鎻℃墜鑰楁椂锛岀粫寮€ ICMP 闄愰€燂紝鏇磋创杩戠湡瀹炰唬鐞嗕綋楠?|
| 甯﹀ | curl 涓嬭浇 Cloudflare / 闃块噷浜?/ 鑵捐浜戦暅鍍?|
| IP | ip-api 鏍囪锛堜唬鐞?鏈烘埧/绉诲姩锛夈€乮pinfo 绫诲瀷銆丳TR 鍙嶈В |
| 绾噣搴?| Spamhaus / SpamCop / Barracuda / SORBS 鍥涜矾 DNSBL |
| 閭眬 | 25/587/465 鍑虹珯杩為€氭€с€佹湰鍦扮洃鍚€?5 banner |
| 璺敱 | NextTrace 涓夌綉鍥炵▼锛堝彲閫夛級 |
| 娴佸獟浣?| YouTube Premium 鍖哄煙銆丯etflix銆丆hatGPT 鍖哄煙锛堝彲閫夛級 |

杈撳嚭鍚屾椂鍐?`/root/vpsprobe-YYYYmmdd-HHMM.md`锛孧arkdown 鏍煎紡鍙洿鎺ヨ创銆?
## 璇存槑

- **ping0.cc 鏈変汉鏈洪獙璇?*锛圕F Turnstile + 闃块噷浜戞粦鍧楋級锛岃剼鏈棤娉曠洿鎺ヨ皟鐢紱绾噣搴︾敤 DNSBL + ip-api + ipinfo 缁勫悎鍒ゅ畾锛岀粨灏炬墦鍗?ping0 閾炬帴渚涙墜鍔ㄥ鏍?- ICMP 涓嶅彲杈剧殑鐩爣涓嶅弬涓庝涪鍖呯粺璁★紝閬垮厤鎶娿€岀 ping銆嶈鍒ゆ垚銆岀嚎璺樊銆?- 鍏ョ珯 25 绔彛鑴氭湰鏃犳硶鑷祴锛岄渶浠庡閮?telnet 鎴栫敤 mxtoolbox 楠岃瘉

## 閫傞厤骞冲彴

Debian / Ubuntu 浼樺厛锛堣嚜鍔?apt 瑁?sysbench銆乮putils-ping锛夈€侰entOS / Alma 闇€鎵嬪姩瑁?`sysbench iputils jq`銆?
## 鑷畾涔?
鑴氭湰椤堕儴 `CONFIG 鍖篳 闆嗕腑浜嗘墍鏈夊彲璋冮」锛?
```bash
PING_TARGETS=(...)   # 寤惰繜娴嬭瘯鐩爣
TCP_TARGETS=(...)    # TCP 鎻℃墜鐩爣
SPEED_TARGETS=(...)  # 娴嬮€熸枃浠?URL
DNSBL_ZONES=(...)    # 榛戝悕鍗曟簮
PING_COUNT=10        # 榛樿閲囨牱鏁?```

鏂板妫€娴嬮」锛氱収 `mod_xxx()` 缁撴瀯鍐欎竴涓嚱鏁帮紝鍦?`main()` 閲岃皟鐢ㄥ嵆鍙€?
## License

MIT
