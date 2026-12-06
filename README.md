# env-sre-lab

A personal SRE lab covering local service stacks, Kubernetes, physical networking, and a PVE-based k3s production practice setup.

## Directories

- `docker-compose/` — Local development service stacks (MySQL, PostgreSQL, Redis, MinIO, Nginx, monitoring, etc.), one independent stack per subdirectory.
- `k8s/` — Kubernetes manifests: bootstrap components, middleware, and lab/workload examples.
- `network/` — Physical network configuration and planning: switches, VLANs, IP addressing, and rack documentation.
- `provisioning/` — Environment provisioning: Ansible playbooks, PKI certificates, and Linux/macOS/Windows operations scripts.
- `pve-minipc/` — PVE-based k3s production practice: Terraform VM provisioning, OS templates, Ansible, GitOps repositories, and operations docs.
