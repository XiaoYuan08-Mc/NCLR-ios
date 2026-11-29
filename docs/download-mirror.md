# 资源加速线路（可选）

启动器准备游戏资源时会直接访问 Mojang 的三个域名。国内直连经常只有几十 KB/s，一个
26.3 客户端的 `client.jar` 加 assets 要跑很久。这个功能让服务端在 `/api/config` 里
下发自建线路，客户端把同样的路径换到加速域名上取，字段留空就继续走官方。

## 配置

`GET https://api.mcfhm.cn/api/config` 增加一个 `downloadMirror` 对象：

```json
{
  "downloadMirror": {
    "pistonMeta": "https://dl.mcfhm.cn/piston-meta",
    "pistonData": "https://dl.mcfhm.cn/piston-data",
    "resources": "https://dl.mcfhm.cn/resources"
  }
}
```

| 字段 | 替换的官方域名 | 客户端拿它下载 |
| --- | --- | --- |
| `pistonMeta` | `piston-meta.mojang.com` | `version_manifest_v2.json`、版本 JSON、资源索引 |
| `pistonData` | `piston-data.mojang.com` | `client.jar` |
| `resources` | `resources.download.minecraft.net` | 每个 asset 对象 |

三个字段都是可选的，只配 `resources` 也能用。客户端只做前缀替换，路径原样保留，所以
反代规则就是「域名换掉、路径不动」：

```
https://piston-meta.mojang.com/mc/game/version_manifest_v2.json
  -> https://dl.mcfhm.cn/piston-meta/mc/game/version_manifest_v2.json

https://piston-data.mojang.com/v1/objects/<sha1>/client.jar
  -> https://dl.mcfhm.cn/piston-data/v1/objects/<sha1>/client.jar

https://resources.download.minecraft.net/ab/abcd...
  -> https://dl.mcfhm.cn/resources/ab/abcd...
```

Nginx 一行就够（`proxy_pass` 末尾带 `/`，路径会原样拼上去）：

```nginx
location /piston-meta/ { proxy_pass https://piston-meta.mojang.com/; }
location /piston-data/ { proxy_pass https://piston-data.mojang.com/; }
location /resources/   { proxy_pass https://resources.download.minecraft.net/; }
```

## 回退

每个请求都是「先加速、失败再回官方」，重试一次：

- `client.jar` 和资源索引由 `downloadWithMirror:` 处理；
- asset 对象在 `NCLRResourcePreparer` 的下载块里单独重试；
- 两个地址相同时（没配 `downloadMirror`）不会多打一次请求。

所以线路挂了只是慢，不会让玩家卡在准备阶段。

## 注意

- 客户端会用版本 JSON 里的 SHA-1 校验每个文件，镜像返回错误内容会被直接判失败，不存在
  「被中间人塞文件」的窗口。
- 这些文件的权利归 Mojang / Microsoft。加速线路做什么、缓存多久、对谁开放，由运营方
  自行决定并承担相应责任；仓库本身不附带任何游戏资源，也不内置镜像地址。
