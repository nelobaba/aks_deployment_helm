# AKS Deployment Helm Chart

## What is this?

This folder is a **Helm chart**. Think of a Helm chart like a recipe book for Kubernetes. Instead of manually creating every single piece of your application one-by-one in Kubernetes, you hand this recipe book to Helm and it builds everything for you automatically — in the right order, with the right settings.

This particular chart deploys **two applications** onto an Azure Kubernetes Service (AKS) cluster:

1. **Demo App** — A React website (frontend) backed by a Node.js Express API (backend)
2. **gRPC User Service** — A Java microservice that talks to other services using gRPC (a high-performance communication protocol)

It also sets up all the plumbing those apps need: certificates, DNS, secrets, networking rules, storage, and a front door (gateway) for internet traffic.

---

## Before You Start — What You Need

Make sure you have these tools installed on your computer. If you type the command and see a version number, you're good.

| Tool | What it does | Check if installed |
|------|--------------|--------------------|
| `kubectl` | Talks to your Kubernetes cluster | `kubectl version --client` |
| `helm` | Installs this chart | `helm version` |
| `az` | Azure CLI — talks to Azure | `az version` |

You also need:

- An **AKS cluster** already created and running in Azure
- An **Azure Container Registry (ACR)** where your Docker images live
- Your Docker images already built and pushed to ACR
- **Cilium** installed on the cluster (handles networking and the gateway)
- **cert-manager** installed on the cluster (handles TLS certificates)
- **External-DNS** installed on the cluster (handles DNS records)
- **Azure Key Vault** set up with your secrets
- **Workload Identity** configured on your AKS cluster
- An **Azure DNS Zone** for your domain (e.g. `manou-tech.com`)

> If any of those words are unfamiliar, don't worry — each one is explained in the [Concepts](#concepts-explained-simply) section at the bottom of this file.

---

## Folder Structure — What Every File Does

```
aks_deployment_helm/
│
├── Chart.yaml                  ← The chart's "birth certificate" (name, version, description)
├── values.yaml                 ← ALL your settings live here. This is the main file you edit.
│
└── templates/                  ← The actual Kubernetes resource definitions (do not edit these
    │                             unless you know what you're doing — they read from values.yaml)
    │
    ├── _helpers.tpl            ← Shared helper snippets reused across templates
    │
    ├── shared/                 ← Resources used by BOTH apps
    │   ├── namespaces.yaml             → Creates the "demo" and "demo-grpc" namespaces
    │   ├── gateway.yaml                → The front door — one gateway handles all internet traffic
    │   └── cert-manager-cluster-issuer.yaml  → Teaches cert-manager how to get TLS certs from Let's Encrypt
    │
    ├── demo/                   ← Everything for the React + Node.js demo app
    │   ├── deployment.yaml             → Runs the nginx (web) and Node.js (API) containers
    │   ├── service.yaml                → Internal addresses so pods can find each other
    │   ├── serviceaccount.yaml         → The app's identity card for talking to Azure
    │   ├── secret-provider-class.yaml  → Instructions for pulling secrets from Azure Key Vault
    │   ├── certificate.yaml            → Requests a TLS certificate for app.manou-tech.com
    │   ├── httproute.yaml              → Routing rules: HTTP → redirect to HTTPS, HTTPS → app
    │   └── cilium-network-policy.yaml  → Firewall rules: who can talk to whom
    │
    └── grpc/                   ← Everything for the Java gRPC service
        ├── deployment.yaml             → Runs the Java gRPC container
        ├── service.yaml                → Internal address for the gRPC service
        ├── serviceaccount.yaml         → The service's identity card for talking to Azure
        ├── secret-provider-class.yaml  → Instructions for pulling secrets from Azure Key Vault
        ├── certificate.yaml            → Requests a TLS certificate for grpc.manou-tech.com
        ├── httproute.yaml              → Routing rules for gRPC traffic
        ├── cilium-network-policy.yaml  → Firewall rules for the gRPC service
        └── netapp-pv-pvc.yaml          → Attaches the Azure NetApp Files NFS storage volume
```

---

## Step 1 — Connect to Your Cluster

Before doing anything with Helm, you need `kubectl` pointed at the right cluster.

```bash
# Replace with your actual resource group and cluster name
az aks get-credentials --resource-group <your-resource-group> --name <your-cluster-name>

# Verify you are connected
kubectl get nodes
```

You should see your cluster nodes listed. If you get an error, you're not connected.

---

## Step 2 — Fill In Your Values

Open `values.yaml` in a text editor. This is the **only file you need to change**. Every blank field (`""`) needs a real value before you deploy.

Here is every field explained:

### `global` — Settings shared by everything

```yaml
global:
  acrRegistry: "manoutechacrdemo.azurecr.io"  # Your ACR login server URL
                                                # Find it: az acr show --name <acr-name> --query loginServer
  imageTag: "latest"                           # The Docker image tag to deploy (e.g. "v1.2.3" or a git SHA)
  subscriptionId: ""                           # Your Azure subscription ID
                                               # Find it: az account show --query id
  dnsResourceGroup: ""                         # Resource group that contains your Azure DNS Zone
  dnsZoneName: "manou-tech.com"                # Your DNS zone (the domain you own)
```

### `namespaces` — Kubernetes namespaces (logical buckets)

```yaml
namespaces:
  demo: demo          # Namespace for the React/Node.js app. Change only if you want a different name.
  grpc: demo-grpc     # Namespace for the Java gRPC service.
```

### `demoWeb` — The nginx/React frontend

```yaml
demoWeb:
  enabled: true               # Set to false to skip deploying the frontend entirely
  replicas: 2                 # How many copies to run (2 = high availability)
  image:
    repository: demo-app-web  # Image name in your ACR (without the registry prefix)
    pullPolicy: IfNotPresent   # Only pull the image if it's not already on the node
  resources:
    requests:                 # Minimum resources guaranteed to this container
      cpu: 50m                #   50 millicores (1/20th of a CPU core)
      memory: 64Mi            #   64 megabytes RAM
    limits:                   # Maximum resources this container can ever use
      cpu: 200m
      memory: 128Mi
```

### `demoApi` — The Node.js Express backend

```yaml
demoApi:
  enabled: true
  replicas: 2
  image:
    repository: demo-app-api
    pullPolicy: IfNotPresent
  env:
    nodeEnv: production       # Sets the NODE_ENV environment variable inside the container
  resources:
    requests:
      cpu: 100m
      memory: 128Mi
    limits:
      cpu: 500m
      memory: 256Mi
```

### `grpcService` — The Java gRPC service

```yaml
grpcService:
  enabled: true
  replicas: 2
  image:
    repository: grpc-user-service
    pullPolicy: IfNotPresent
  env:
    azureStorageContainer: resumes        # Azure Blob Storage container name for resume files
    azureNetappMountPath: /mnt/netapp     # Where the NFS volume is mounted inside the container
  resources:
    requests:
      cpu: 200m
      memory: 256Mi
    limits:
      cpu: 1000m               # 1 full CPU core
      memory: 512Mi
```

### `workloadIdentity` — Azure managed identity client IDs

This is how your apps authenticate to Azure services (Key Vault, Storage, etc.) **without any passwords**. Each app gets its own managed identity.

```yaml
workloadIdentity:
  appClientId: ""          # Client ID of the managed identity assigned to the demo app
  grpcClientId: ""         # Client ID of the managed identity assigned to the gRPC service
  certManagerClientId: ""  # Client ID of the managed identity assigned to cert-manager (for DNS-01 challenge)
```

To find a managed identity's client ID:
```bash
az identity show --name <identity-name> --resource-group <rg> --query clientId
```

### `keyVault` — Azure Key Vault settings

```yaml
keyVault:
  name: "kv-demo-app"   # The name of your Key Vault (just the short name, not the full URL)
  tenantId: ""          # Your Azure AD tenant ID
                        # Find it: az account show --query tenantId
```

### `ingress` — Public hostnames

```yaml
ingress:
  appHostname: "app.manou-tech.com"    # The public URL for the React app
  grpcHostname: "grpc.manou-tech.com"  # The public URL for the gRPC service
```

These must be subdomains of your DNS zone (`dnsZoneName`). External-DNS will automatically create the DNS records for you.

### `certManager` — TLS certificate settings

```yaml
certManager:
  acmeEmail: "manoutechconsulting@gmail.com"  # Your email (Let's Encrypt sends expiry warnings here)
  clusterIssuerName: letsencrypt-prod          # Name of the ClusterIssuer resource (do not change)
  environment: production                       # Use "staging" for testing to avoid Let's Encrypt rate limits
```

> **Warning:** Let's Encrypt production has strict rate limits (5 certificates per domain per week). Use `environment: staging` while testing. Staging certificates are not trusted by browsers but are unlimited.

### `netapp` — Azure NetApp Files (NFS storage for the gRPC service)

```yaml
netapp:
  enabled: true         # Set to false if the gRPC service does not need NFS storage
  nfsServer: ""         # IP address of the Azure NetApp Files NFS mount target
                        # Find it in Azure Portal → NetApp account → Volumes → Mount instructions
  nfsPath: ""           # The NFS export path (e.g. /resumes)
  capacity: 100Gi       # Must match the capacity of the NetApp volume
```

### `networkPolicy` — Cilium firewall rules

```yaml
networkPolicy:
  enabled: true   # Set to false to skip creating CiliumNetworkPolicy resources
                  # Only disable this for debugging. Always keep it true in production.
```

---

## Step 3 — Install the Chart

Once `values.yaml` is filled in, install the chart with:

```bash
helm install aks-demo /Users/numunna/development/azure/hpc-azure/gitOps/aks_deployment_helm \
  --namespace default \
  --create-namespace
```

Breaking that command down:
- `helm install` — tells Helm to install (not upgrade) the chart
- `aks-demo` — the name you give this specific installation (called a "release")
- The path after it — where the chart lives on your disk
- `--namespace default` — which namespace Helm itself will track state in (not the app namespaces)

### Passing secret values on the command line

Do **not** put real IDs into `values.yaml` if the file is committed to Git. Instead, pass them at install time:

```bash
helm install aks-demo /Users/numunna/development/azure/hpc-azure/gitOps/aks_deployment_helm \
  --set global.subscriptionId="YOUR_SUBSCRIPTION_ID" \
  --set global.dnsResourceGroup="YOUR_DNS_RG" \
  --set workloadIdentity.appClientId="YOUR_APP_CLIENT_ID" \
  --set workloadIdentity.grpcClientId="YOUR_GRPC_CLIENT_ID" \
  --set workloadIdentity.certManagerClientId="YOUR_CERTMGR_CLIENT_ID" \
  --set keyVault.tenantId="YOUR_TENANT_ID" \
  --set netapp.nfsServer="YOUR_NFS_IP" \
  --set netapp.nfsPath="/resumes"
```

---

## Step 4 — Check That Everything Is Running

After installing, watch Kubernetes bring everything up:

```bash
# Check pods in the demo namespace
kubectl get pods -n demo

# Check pods in the gRPC namespace
kubectl get pods -n demo-grpc

# Check the gateway got an external IP from Azure Load Balancer
kubectl get gateway -n demo

# Check TLS certificates were issued (takes 1-2 minutes)
kubectl get certificate -n demo

# Check DNS records were created (takes 1-5 minutes)
kubectl get httproute -n demo
kubectl get httproute -n demo-grpc
```

**What "Running" looks like:**

```
NAME                        READY   STATUS    RESTARTS   AGE
demo-web-7d9f8b5c4-xk2pq    1/1     Running   0          2m
demo-web-7d9f8b5c4-lm7rt    1/1     Running   0          2m
demo-api-6b8c9d7f4-hn3sw    1/1     Running   0          2m
demo-api-6b8c9d7f4-vp9qx    1/1     Running   0          2m
```

If a pod is stuck in `Pending`, `CrashLoopBackOff`, or `ImagePullBackOff`, see the [Troubleshooting](#troubleshooting) section.

---

## Updating the Deployment

When you change something (new image tag, more replicas, config change), use `helm upgrade` instead of `helm install`:

```bash
# Deploy a new image version
helm upgrade aks-demo /Users/numunna/development/azure/hpc-azure/gitOps/aks_deployment_helm \
  --set global.imageTag="v2.0.0"

# Scale up replicas
helm upgrade aks-demo /Users/numunna/development/azure/hpc-azure/gitOps/aks_deployment_helm \
  --set demoWeb.replicas=4 \
  --set demoApi.replicas=4
```

> `helm upgrade` only changes what you tell it to change. Everything else stays the same.

---

## Rolling Back

If an upgrade breaks something, Helm can roll back to the previous version in seconds:

```bash
# See the history of this release
helm history aks-demo

# Roll back to the previous version
helm rollback aks-demo

# Roll back to a specific revision number
helm rollback aks-demo 2
```

---

## Uninstalling

To remove everything this chart created:

```bash
helm uninstall aks-demo
```

> **Note:** The Namespaces (`demo` and `demo-grpc`) and the PersistentVolume (`netapp-resumes-pv`) are created by this chart but **may not be deleted** by `helm uninstall` in all configurations. Delete them manually if needed:
> ```bash
> kubectl delete namespace demo demo-grpc
> kubectl delete pv netapp-resumes-pv
> ```

---

## Troubleshooting

### Pod is stuck in `ImagePullBackOff`

The cluster cannot download the Docker image from ACR.

```bash
# See the exact error
kubectl describe pod <pod-name> -n demo
```

Common fixes:
- Make sure the image tag in `values.yaml` (`global.imageTag`) actually exists in ACR
- Make sure the AKS cluster has permission to pull from the ACR:
  ```bash
  az aks update --name <cluster> --resource-group <rg> --attach-acr <acr-name>
  ```

### Pod is stuck in `CrashLoopBackOff`

The container starts but immediately crashes.

```bash
# See the application logs
kubectl logs <pod-name> -n demo

# See logs from the previous crashed instance
kubectl logs <pod-name> -n demo --previous
```

### Pod is stuck in `Pending`

Kubernetes cannot find a node to schedule the pod on.

```bash
kubectl describe pod <pod-name> -n demo
```

Look for `Events` at the bottom. Common causes:
- Not enough CPU/memory on the nodes (reduce resource `requests` in `values.yaml`)
- The topology spread constraint requires more nodes than exist in the cluster

### Certificate is stuck in `False` / not issued

```bash
kubectl describe certificate demo-app-tls -n demo
kubectl get certificaterequest -n demo
kubectl get challenges -n cert-manager
```

Common causes:
- `workloadIdentity.certManagerClientId` is wrong or the managed identity lacks permissions on the DNS zone
- DNS zone name or resource group is incorrect in `values.yaml`
- You hit Let's Encrypt rate limits — switch to `certManager.environment: staging`

### Secrets are not available (`demo-app-kv-secrets` not found)

```bash
kubectl describe secretproviderclass demo-app-secrets -n demo
```

Common causes:
- The Key Vault name (`keyVault.name`) is wrong
- The managed identity (`workloadIdentity.appClientId`) does not have `Key Vault Secrets User` role on the vault
- The secret names in Key Vault don't exactly match what the chart expects (`db-host`, `api-key`, `app-env`)

### Gateway has no external IP

```bash
kubectl get gateway demo-gateway -n demo
kubectl describe gateway demo-gateway -n demo
```

If `ADDRESS` is empty, Cilium's gateway controller may not be running. Check:
```bash
kubectl get pods -n kube-system -l app.kubernetes.io/name=cilium
```

---

## Concepts Explained Simply

### What is Kubernetes?

Kubernetes (K8s) is a system that runs your applications in containers and keeps them healthy. If a container crashes, Kubernetes restarts it. If you want 5 copies running, Kubernetes makes sure there are always 5. Think of it as a self-healing robot manager for your apps.

### What is AKS?

Azure Kubernetes Service. Microsoft runs and manages the Kubernetes control plane for you. You just provision worker nodes and deploy your apps.

### What is a Helm chart?

A package for Kubernetes — like an `apt` package for Ubuntu or a `brew` formula for Mac. A chart bundles all the Kubernetes YAML files for an application together with configurable values, so you can install the whole thing in one command.

### What is a Namespace?

A logical partition inside a Kubernetes cluster. It's like a folder. Resources in `demo` are isolated from resources in `demo-grpc`. This helps with organization and security.

### What is a Deployment?

A Kubernetes resource that says "run N copies of this container and keep them running." If one crashes, the Deployment replaces it.

### What is a Service?

A stable internal address for a set of pods. Pods come and go (they get new IPs when restarted), but the Service address never changes. Other pods use the Service name to talk to each other.

### What is a Gateway?

The front door to your cluster from the internet. This chart uses a **Cilium Gateway** which is backed by an Azure Load Balancer. All HTTPS traffic from the internet arrives here first, and the gateway routes it to the right app based on the hostname and path.

### What is an HTTPRoute?

A rule attached to the Gateway that says "if the request's hostname is X and path starts with Y, send it to service Z." It's like a traffic director inside the gateway.

### What is cert-manager?

A Kubernetes add-on that automatically gets and renews TLS certificates (the HTTPS padlock) from Let's Encrypt. You don't need to manually manage certificates ever again.

### What is Let's Encrypt?

A free, automated certificate authority. It issues the TLS certificates that make HTTPS work. The DNS-01 challenge used here proves you own the domain by having cert-manager create a temporary DNS record in your Azure DNS zone.

### What is a ClusterIssuer?

A cert-manager resource that says "here's how to get certificates." This chart creates one that uses Let's Encrypt via Azure DNS.

### What is External-DNS?

A Kubernetes add-on that watches for new hostnames in Gateway and HTTPRoute resources and automatically creates DNS records in your Azure DNS zone. You never need to manually add A records.

### What is Workload Identity?

A way for pods running in AKS to authenticate to Azure services (Key Vault, Storage, etc.) without storing any passwords or secrets. Each pod gets a managed identity token automatically injected. It's the modern, secure alternative to putting credentials in environment variables.

### What is Azure Key Vault?

A secure vault in Azure for storing secrets (passwords, connection strings, API keys). This chart uses the **CSI Secrets Store driver** to mount secrets from Key Vault directly into pods as environment variables. Secrets are never stored in Kubernetes itself.

### What is a SecretProviderClass?

A Kubernetes resource (from the CSI Secrets Store add-on) that tells the driver: "pull these specific secrets from this Key Vault and make them available as a Kubernetes Secret." The pods then read them as normal environment variables.

### What is a CiliumNetworkPolicy?

A firewall rule for your pods, enforced by Cilium at the network layer. This chart creates policies that follow the **principle of least privilege** — each pod can only talk to the specific other pods and ports it actually needs. Everything else is blocked by default.

### What is gRPC?

A high-performance communication protocol built on HTTP/2. Instead of JSON over HTTP like a REST API, gRPC uses Protocol Buffers (a compact binary format) and typed service definitions. It's faster and more efficient for service-to-service communication.

### What is Azure NetApp Files?

A fully managed NFS (network file system) service in Azure. The Java gRPC service uses it to store resume files that need to be accessible from all pods simultaneously (`ReadWriteMany`). A regular Kubernetes volume can only be attached to one pod at a time — NFS solves that.

### What is a PersistentVolume / PersistentVolumeClaim?

A PersistentVolume (PV) is the actual storage (the NFS share). A PersistentVolumeClaim (PVC) is a pod's request to use that storage. The chart creates both: the PV pointing at the Azure NetApp NFS server, and the PVC in the `demo-grpc` namespace that binds to it.

---

## Quick Reference — Key Secrets in Azure Key Vault

The chart expects these exact secret names to exist in your Key Vault:

**For the demo app** (`demo` namespace):

| Key Vault secret name | Environment variable in pod |
|-----------------------|-----------------------------|
| `db-host`             | `DB_HOST`                   |
| `api-key`             | `API_KEY`                   |
| `app-env`             | `APP_ENV`                   |

**For the gRPC service** (`demo-grpc` namespace):

| Key Vault secret name    | Environment variable in pod        |
|--------------------------|------------------------------------|
| `db-host`                | `DB_HOST`                          |
| `db-name`                | `DB_NAME`                          |
| `db-user`                | `DB_USER`                          |
| `db-password`            | `DB_PASSWORD`                      |
| `storage-account-url`    | `AZURE_STORAGE_ACCOUNT_URL`        |

If a secret name in Key Vault doesn't exactly match the above, the pod will fail to start.

---

## Quick Reference — Ports

| App | Port | Protocol | Purpose |
|-----|------|----------|---------|
| demo-web (nginx) | 8080 | HTTP | Serves React static files + proxies `/api/*` |
| demo-api (Node.js) | 8080 | HTTP | Express REST API |
| grpc-user-service | 50051 | gRPC (HTTP/2) | gRPC service endpoint |
| grpc-user-service | 8080 | HTTP | Spring Boot Actuator health checks |
| Gateway (external) | 443 | HTTPS | All inbound internet traffic |
| Gateway (external) | 80 | HTTP | Redirects to HTTPS |

---

## Quick Reference — Useful Commands

```bash
# List all Helm releases
helm list

# Show the values currently in use for a release
helm get values aks-demo

# Preview what the chart would generate without installing
helm template aks-demo . --set global.imageTag=v1.0.0

# Validate the chart for errors
helm lint .

# See Kubernetes events (good for debugging)
kubectl get events -n demo --sort-by='.lastTimestamp'
kubectl get events -n demo-grpc --sort-by='.lastTimestamp'

# Watch pods come up in real time
kubectl get pods -n demo -w
kubectl get pods -n demo-grpc -w

# Get logs from a running pod
kubectl logs -l app=demo-api -n demo --tail=100

# Open a shell inside a running pod (for debugging)
kubectl exec -it <pod-name> -n demo -- sh
```
