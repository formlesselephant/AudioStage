# AS-039-RES-025 r1
Submitted · 报告已冻结；本人前台已退出，无后台，资源已释放 · LOAD-0，未占窗口，无 W。仅本目录 STATUS.md、REPORT.md。

独立预期：成功交付不得把已分配容量当作当前有效样本。正控等长同起点；反控长窗后短窗、不同半窗标记、同时间重拉和不足容量；若有上游强制拒绝、正确定位或隔离旧尾则推翻对应风险。只查公开声明与固定对象，不推断真实请求频度、动态结果或堆越界。

源码前 E1：macOS SDK 27.2，System/Library/Frameworks/AudioToolbox.framework/Headers/AUAudioUnit.h:90–106 “input requested”；调用 AU 提供有效数据指针和匹配字节数，宿主可填入或换自有地址，须保持到 “next render cycle”；错误输入无效。下游变速等 sample time 可无效；CoreAudioTypes.framework/Headers/CoreAudioBaseTypes.h:825–828 “sample frame time is valid” 看标志。AUAudioUnit.h:119–141、536–544 输出与最大帧另约；未见强制等长、次数、偏移算法或窗外专用错误码。按同轴有效时间检查子窗，无法定位则拒绝优于猜测。

E2：借址超窗可暴露上窗尾；同轴分拉忽略偏移。无实跑。实际写集已核，仅本人两份交接。
REPORT.md SHA-256 `434377944615ec1e6abf18010266a88cdd36e34447450c73b450f15bf47b63e8`
