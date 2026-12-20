# m1ddc

MouseEasy 的 [外接显示器控制](../../LinearMouse/DisplayControl/ExternalMonitor.swift) 将 [waydabber/m1ddc 的这个版本](https://github.com/waydabber/m1ddc/tree/13d3c78010cf0d6e04cbfd5875cf55c2eaa2d5c7) 中的部分实现移植到 Swift，沿用其 [MIT 许可证](../../LinearMouse/ThirdPartyNotices/m1ddc.txt)。

保留 IOAVService 硬件通信、MCDP29xx 端口处理和 DDC/CI 数据包校验。只开放亮度、音量、静音三项。使用系统的显示器路径和外接服务的端口名进行唯一匹配，找不到唯一匹配时跳过该设备。未引入命令行程序。
