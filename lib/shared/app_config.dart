// 鑱岃矗: 搴旂敤绾у埆缂栬瘧鏈熷父閲忥紙鐗堟湰鍙枫€佸姛鑳藉紑鍏炽€佷骇鍝佺嚎銆佸尶鍚嶄笂鎶ュ湴鍧€銆佸弽棣堟笭閬撱€佸尶鍚嶈瘖鏂叕鍏卞ご锛?
// 鍏宠仈鏂囦欢:
//   lib/shared/providers/trace_providers.dart
//   lib/shared/providers/anonymous_reporting_providers.dart
//   lib/shared/logger/startup_failure_reporter.dart
//   lib/shared/widgets/ai/chat/feedback_dialog.dart
//   release.sh (鐗堟湰鍙峰悓姝?
//

/// 搴旂敤鐗堟湰鍙枫€?
/// 涓?pubspec.yaml 鐨?version 瀛楁淇濇寔鍚屾锛岀敱 release.sh 涓€鍚屾洿鏂般€?
/// 渚涢渶瑕佸悓姝ヨ幏鍙栫増鏈彿鐨勫満鏅娇鐢紙濡傚尶鍚嶄笂鎶ワ級锛岄伩鍏?PackageInfo 寮傛璋冪敤銆?
const appVersion = '0.6.42';

/// 鍖垮悕璇婃柇鎺ユ敹鍦板潃锛屽寘鍚畬鏁磋矾寰勶紱璇锋眰涓嶈拷鍔犱笟鍔?API 鍚庣紑銆?
/// 涓虹┖琛ㄧず鏈瀯寤轰笉鎺ュ尶鍚嶈瘖鏂細涓嶄笂鎶ワ紝涔熶笉灞曠ず opt-in 鍏ュ彛銆?
const anonymousReportingBaseUrl = '';

/// 鍏紑浠撳簱鍦板潃锛涘叧浜庨〉涓庡弽棣堢殑 GitHub Issue 閮芥寚鍚戣繖閲屻€?
const revericGitHubRepoUrl = 'https://github.com/zhnn456/shutong-studio';

/// 鎶€鑳藉箍鍦哄彧璇诲彇鍏紑閾炬帴鐩綍锛屽鍏ユ部鐢ㄥ悇鏉ユ簮骞冲彴鐨勭幇鏈夋祦绋嬨€?
const revericSkillsCatalogUrl =
    'https://raw.githubusercontent.com/looplj/reveric-skills/main/catalog.json';

/// 鎻掍欢甯傚満瀹樻柟绱㈠紩鍦板潃锛岀敱 Cloudflare R2 鍒嗗彂銆?
const revericPluginMarketplaceIndexUrl =
    'https://downloads.reveric.app/plugins/index.json';

/// 瑙勫垯搴撶儹鏇存竻鍗曞湴鍧€锛氭竻鍗曚笌鍚勬暟鎹枃浠跺悓鐩綍锛岀増鏈彿閫掑鍗冲彲鐑洿銆?
/// 涓虹┖琛ㄧず鍙娇鐢ㄥ畨瑁呭寘鍐呯疆瑙勫垯搴擄紝涓嶅彂缃戠粶璇锋眰銆?
const revericRulePackManifestUrl =
    'https://debiaoai.com/shutong/rule_packs/manifest.json';

/// AGPLv3 绗?7 鏉￠檮鍔犳潯娆捐姹備慨鏀圭増淇濈暀鐨勪綔鑰呯讲鍚嶏紝涓?NOTICES 淇濇寔涓€鑷达紝涓嶅仛鏈湴鍖栥€?
const revericAttribution = 'Based on Reveric by looplj.';

/// 涓婃父鍘熼」鐩湴鍧€锛欰GPLv3 绗?7 鏉￠檮鍔犳潯娆捐姹備慨鏀圭増淇濈暀鐨勫彲瑙侀摼鎺ワ紝鎸囧悜 looplj/reveric 鏈韩銆?
const revericUpstreamUrl = 'https://github.com/looplj/reveric';

/// 鏈蒋浠舵墍鍩轰簬鐨勪笂娓哥増鏈熀绾匡紙涓婃父 tag v0.10.8 / commit c665d47e锛?026-12-01锛夈€?
/// 璇ュ熀绾垮強鏇存棭鐨勪笂娓镐唬鐮佷负 AGPLv3锛涗笂娓歌嚜 v0.11.0 璧锋敼鐢ㄩ潪寮€婧愮殑 Source Available 璁稿彲锛?
/// 鎴戜滑涓嶅啀鍙栫敤锛岃瑙佷粨搴撴牴鐩綍 UPSTREAM.md銆?
const revericUpstreamBaselineVersion = 'v0.10.8';

/// 鍋滄璺熻繘涓婃父鐨勮捣濮嬫棩鏈熴€傛鍚庢湰杞欢鐢辨湰椤圭洰寮€鍙戣€呯嫭绔嬬淮鎶わ紝涓嶅啀鍚堝苟鎴栨憳鍙栦笂娓镐唬鐮併€?
const revericUpstreamFrozenSince = '2026-12-06';

/// 鎺ユ敹绉佷笅鍙嶉鐨勯偖绠憋紱璇婃柇鏂囦欢鍚綔鍝佸唴瀹癸紝鍙€氳繃閭欢鑰岄潪鍏紑 Issue 鍙戦€併€?
const revericFeedbackEmail = '282063152@qq.com';

/// 浜у搧绾跨紪鐮侊紝閫氳繃 X-Product-Code 璇锋眰澶村彂閫佺粰鍖垮悕璇婃柇鎺ユ敹绔紱
/// 瀹㈡湇鐣欒█鐨?`product` 瀛楁涔熷鐢ㄨ缂栫爜锛屼究浜庡悗鍙版寜杞欢/浜у搧鍖哄垎鐣欒█銆?
/// 涔︾AI鍐欎綔 = writer锛涢哺鍠淎I = whale锛涘悗缁柊浜у搧鍦ㄦ杩藉姞绋冲畾缂栫爜銆?
const revericProductCode = 'writer';

/// 浜у搧绾垮睍绀哄悕锛堟彁浜ょ暀瑷€鏃堕殢 `product_name` 涓婃姤锛屼緵鍚庡彴鍒嗙粍灞曠ず锛夈€?
const revericProductName = '涔︾AI鍐欎綔';

/// 鍖垮悕璇婃柇 API 鍏叡璇锋眰澶淬€?
final revericApiHeaders = <String, String>{
  'Content-Type': 'application/json',
  'X-Product-Code': revericProductCode,
};

/// 鐢ㄦ埛涓诲姩鎻愪氦鏃ュ織涓庝細璇濈殑璇婃柇鍚庣锛屼笌鍖垮悕浜嬩欢涓婃姤鐙珛銆?
const diagnosticsBaseUrl = 'https://diagnostics.reveric.app';

/// 鏋勬€濈敾甯冪殑 UI銆佸伐鍏蜂笌鍐呯疆鎶€鑳藉叆鍙ｏ紱涓嶅奖鍝嶈棰戝埗浣滅敾甯冦€?
const ideationCanvasEnabled = bool.fromEnvironment(
  'ENABLE_IDEATION_CANVAS',
  defaultValue: false,
);
