htpasswd 默认是 admin admin

需要 v2.1.23 及以上，低于这个版本默认拉取镜像所有架构

# docker
```bash
docker pull ghcr.io/project-zot/zot:v2.1.23

docker run -p 5000:5000 ghcr.io/project-zot/zot:v2.1.23
```