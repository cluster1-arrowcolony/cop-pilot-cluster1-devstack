# COP-PILOT Cluster 1 devstack

A one-command development environment for the COP-PILOT (Grant Agreement 101189819) Cluster 1
stack: **ColonyOS** and the **Kolony** operator on a local Kubernetes cluster, optionally driven by
**ETSI OpenSlice**, either a local instance or the shared Cluster 1 instance at RISE ICE.

It is meant for development and testing: trying how OpenSlice orders are deployed through
ColonyOS, and developing executors and service specifications on your own machine. An
OpenSlice that is part of the COP-PILOT platform is set up as the
[COP-PILOT open call technical documentation](https://github.com/cop-pilot-eu/oc-technical-documentation)
describes; the devstack's local OpenSlice is separate from it.

```
             OpenSlice (local, or ICE)  -- service order -+
                                                          | Artemis (JMS)
  +- k3d cluster -----------------------------------------v--------------+
  |  CRIDGE -- creates Blueprint CRs in the order's namespace            |
  |  Kolony -- syncs Blueprints/BlueprintDefinitions/ColonyProcesses --+ |
  |  ColonyOS server + TimescaleDB  <----------------------------------+ |
  +----------------------------^-----------------------------------------+
                               | k3d Docker network
  docker-reconciler -- starts executor containers for Blueprints at its location
```

## Requirements

- Docker: Linux, macOS (Docker Desktop, OrbStack, Colima) or Windows with WSL2.
- `bash`, `make`, `curl`, `jq`, `git`, `openssl`.
- About 4 CPUs and 4 GB RAM free for the core stack; another 8 GB for `OPENSLICE=local`.
- Free local ports 6550, 50080 and 8090 (configurable, see below).

`make tools` downloads pinned copies of k3d, kubectl, helm and the colonies CLI into
`.devstack/bin`, so nothing else has to be installed. It checks each download against
`checksums.txt` and stops on a mismatch.

If Docker is installed as a snap (Ubuntu), keep this checkout under your home directory. Snap
Docker cannot read files under `/tmp`.

## Quick start

```bash
cp devstack.env.example devstack.env   # optional; set CLUSTER_NAME at least if you use ICE
make up                                # about a minute; ColonyOS + Kolony + reconciler
make test                              # Blueprint -> executor -> function call, ~20 s
source .devstack/colonies.env          # colonies CLI and kubectl against the devstack
colonies executor ls
kubectl get blueprints -A
```

`make down` deletes the cluster and containers, and with them everything stored in the cluster,
such as a local OpenSlice's catalog. It keeps your keys, so the next `make up` comes back with the
same colony. It also keeps the image caches (see below), so the new cluster does not download its
images again. `make clean` removes everything, including keys, tools and the caches.

To pause the stack instead, `make stop` stops the cluster, the reconcilers, the executors they
started and, when no other devstack runs, the image caches. Nothing is deleted, and `make start`
brings back what was running. A stopped stack stays down after a reboot.

## OpenSlice modes

Set `OPENSLICE` in `devstack.env`, or on the command line: `make up OPENSLICE=local`.

| Mode | What you get |
|---|---|
| `none` (default) | ColonyOS and Kolony only. Apply Blueprint CRs yourself. |
| `local` | OpenSlice 2025Q4 in the same cluster at **http://openslice.localhost:8090** (or `OPENSLICE_URL`), with CRIDGE managing this cluster. |
| `ice` | This cluster is attached to the shared Cluster 1 OpenSlice at RISE ICE. |

### `local`

The first `make up` pulls about 5 GB of images and takes a few minutes. Log in to the portal as
`devstack`; the password is `OPENSLICE_PASSWORD` in `.devstack/identities.env`. Browsers and curl
resolve `*.localhost` to your machine without any DNS setup.

The OpenSlice chart's own passwords are public, including Keycloak's admin password, and the
portal's URL also serves Keycloak's admin console (`/auth/admin`). So the devstack generates
OpenSlice's passwords too and keeps them in `identities.env`: `OPENSLICE_KEYCLOAK_ADMIN_PASSWORD`
for the Keycloak user `admin`, and `OPENSLICE_BROKER_PASSWORD` and `OPENSLICE_DB_*` for the
broker and MySQL. An OpenSlice installed by an earlier version of the devstack keeps the chart's
passwords, and `make up` warns about it until it is recreated with `make down` and `make up`.

`make test` then also places a real service order. It creates an RFSS from the Blueprint CRD,
wraps it in a bundled CFSS, orders and acknowledges it, and waits for the Blueprint CR in the
order's namespace, the executor and the completed order. Then it terminates the service and
checks that everything is removed.

#### Connecting the devstack's OpenSlice to the platform (SIF, HypO)

The devstack is for development and testing. A partner's platform OpenSlice is set up as the
[COP-PILOT open call technical documentation](https://github.com/cop-pilot-eu/oc-technical-documentation)
describes, but the devstack's own OpenSlice can still be connected as a platform instance, for
example for a demonstration. It then joins as that documentation describes: the Secure
Integration Fabric (SIF, OpenZiti) exposes it, and the Hyper Orchestrator (HypO) is peered with
it.

The devstack takes the place of the documentation's OpenSlice installation (the DO layer). It
already has the NGINX ingress the DO guide requires, as a NodePort service over HTTP. Keycloak's
HTTPS setting needs no change either. The ingress passes every client to Keycloak with an internal
address, so Keycloak never demands HTTPS.

Set the root URL the guide asks for, `http://<host-ip>:<port>`, as `OPENSLICE_URL` in
`devstack.env`, with the address of the Linux host that runs the devstack and its Ziti tunneler.
The platform must use exactly this URL, because Keycloak names a token's issuer after the address
it was requested at, and the OpenSlice services reject tokens issued at any other. A peer using
another URL logs in but gets HTTP 401 on every call.

| Setting | Default | Meaning |
|---|---|---|
| `OPENSLICE_URL` | `http://openslice.localhost:8090` | the URL of the portal and APIs, for browsers, peers and the pods |
| `OPENSLICE_BIND` | the URL's address if it is an IPv4 address, else `127.0.0.1` | the host address the port is published on |

The port comes from the URL (80 when it names none); `OPENSLICE_HOST_PORT` is the older way to
set only the port. k3d fixes published ports when it creates the cluster, so a new port or
address needs `make down` and `make up`; a new host name only `make openslice`. The pods reach an
IP address through the host and a host name through a DNS rewrite to the ingress; on the host, a
host name other than `*.localhost` must resolve to `OPENSLICE_BIND`.

OpenSlice is then published on that address, over plain HTTP, to everyone who can reach it, and
Docker's port rules bypass host firewalls such as ufw (`make up` warns about it). Block the port
in front of the host so that only the Ziti tunneler on the host reaches it.

`make peering-check` does what the platform does, from your host: it checks that OpenSlice runs
with `OPENSLICE_URL`, that Keycloak issues tokens there, logs in with a password grant on the
`osapiWebClientId` client and reads the service catalog. It logs in as `devstack` unless you set
`OSL_USER` and `OSL_PASSWORD`. The platform lists only customer-facing service specifications.

Joining, step by step, with the guide's sections in brackets:

1. Run `make up` and `make test` with the `OPENSLICE_URL` you will keep. `make test` briefly puts
   a test service specification in the catalog, so run it before the peering.
2. Get access to CloudZiti from the NETC team, create the identity `openslice-oc1-<company>` and
   enroll the host with their script, which installs the Ziti tunneler (needs Linux and sudo)
   (SIF).
3. Create the account HypO logs in with, `oc-<your-username>` with administrator rights in the
   realm `openslice` (ESO): `scripts/osl-user.sh oc-<your-username> USER,ADMIN` prints its
   password (or set `OSL_USER_PASSWORD`). The same script gives a program its own account, for
   example `scripts/osl-user.sh reporter USER` for one that only orders and PATCHes services.
   The Keycloak admin password is `OPENSLICE_KEYCLOAK_ADMIN_PASSWORD` in `.devstack/identities.env`.
   Check the account with `make peering-check OSL_USER=oc-<your-username> OSL_PASSWORD=<password>`.
4. Ask the NETC team to run the pipelines that expose your OpenSlice in CloudZiti and peer it
   with HypO, giving them `OPENSLICE_URL` and that account (ESO).
5. Name your catalog and services as the guide describes, and have the names approved (DO).

The DO guide deploys applications with ArgoCD. In the devstack, OpenSlice deploys through
ColonyOS: CRIDGE may create only Kolony's Blueprints and ColonyProcesses (see
"What OpenSlice may do in your cluster"), so an order for an ArgoCD Application is refused
unless `ARGOCD=on` (see "Helm charts through Argo CD"). Other operators' resources are allowed
only when listed in `CRIDGE_RESOURCES`, and only in order namespaces (see "Your own Kubernetes
operator").

Once peered, don't run `make down` or `make clean`: they delete the cluster and with it
OpenSlice's data, including the catalog the platform has read. Restarting the host is fine.

### `ice`

OpenSlice talks to clusters only through CRIDGE, and CRIDGE talks to OpenSlice only over its
Artemis broker. So instead of letting ICE into your machine, the devstack runs its own CRIDGE that
dials **out** to the ICE broker. OSOM sends each CR request to every CRIDGE and the one for the
matching cluster handles it, so many developers can share ICE. Your cluster shows up in the ICE
catalog as `k3d-<CLUSTER_NAME>@https://k3d-<CLUSTER_NAME>-server-0:6443/`, so **pick a unique
`CLUSTER_NAME`**.

`ice` mode needs, from the ICE OpenSlice's administrators:

- its URL (`OSL_ICE_URL`) and an OpenSlice account (`OSL_USER`, `OSL_PASSWORD`) for the portal,
  `make test` and `make retarget`;
- broker credentials (`OSL_BROKER_USER`, `OSL_BROKER_PASSWORD`);
- a way to reach the broker, set with `OSL_ICE_TRANSPORT`:

| Transport | For | Settings |
|---|---|---|
| `ziti` (default) | partners | `OSL_ICE_ZITI_IDENTITY=/path/to/enrolled-identity.json` (see below), `OSL_ICE_ZITI_SERVICE` (default `openslice-cluster1-ice-artemis`) |
| `ssh` | those with an account on the OpenSlice VM | `OSL_ICE_SSH=<user>@<host>`, `OSL_ICE_SSH_KEY=~/.ssh/<key>` (without a passphrase) |
| `direct` | VPN or other routed access | `OSL_ICE_BROKER=tcp://<host>:61616` |

With `ziti`, the Ziti admins give you a one-time enrollment token (a `.jwt` file) for an identity
that may dial the broker service. Enroll it with `make ziti-enroll JWT=<file.jwt>` before it
expires: it runs the pinned `ziti` CLI image as you, installs nothing on the host, and writes the
identity, with its private key, to `.devstack/ziti/<name>.json` for `OSL_ICE_ZITI_IDENTITY`. No
tunneler runs on the host and nothing is published: the tunnel pod only dials the broker.

With `ssh`, the tunnel trusts only the VM host key in `~/.ssh/known_hosts` (or
`OSL_ICE_SSH_KNOWN_HOSTS`). Log in once with `ssh <user>@<host>` and check the
fingerprint with the ICE admins before the first `make up`.

The broker connection and CRIDGE run in the `openslice-bridge` namespace.

### What OpenSlice may do in your cluster

Whoever can order a spec for your cluster in OpenSlice acts in it through CRIDGE. With `ice`, that
is anyone with suitable rights on the shared ICE instance, and the docker-reconciler runs what
they order on your machine's Docker. So in both modes CRIDGE does not get the cluster admin but
the `cridge/cridge` ServiceAccount from `manifests/cridge-access.yaml`:

- It may create, change and delete Blueprints and ColonyProcesses, and create and delete
  namespaces, but only namespaces labelled `org.etsi.osl`, which it creates per order. It cannot
  create Pods, BlueprintDefinitions or anything else.
- It may also create `CellDeployment`s, which must have a `service` and a `version`, both text (quote a
  version such as `"1.0"`), and nothing else. An executor of
  [StyrOps](https://github.com/styrops) at the site sets up the cells, and what they may do is decided there.
- Other Blueprints it creates must be `ExecutorDeployment`s or `DockerDeployment`s that use only the
  fields the docker-reconciler defines, and may not ask for privileged containers, host mounts
  or host ports.
- It can read Secrets, Services and ConfigMaps only in namespaces named like an order ID (a
  UUID), where it watches them. RBAC cannot grant rights in namespaces that do not exist yet, so
  a rule in the API server's authorization config (`apiserver/authorization.yaml`) refuses these
  reads everywhere else, such as the colony key in `kolony` and the ColonyOS server key. A
  refused read shows up as an internal server error (500). A cluster created before this rule
  existed does not have it, and `make up` warns about that; recreate it with `make down` and
  `make up`.

`make test` checks these limits (`scripts/test-cridge-access.sh`). Blueprints and namespaces you
create yourself are not restricted.

### Your own Kubernetes operator

Kolony is one operator that handles OpenSlice orders; for some services, an operator of your
own can be easier to use. CRIDGE publishes your operator's CRD in the OpenSlice catalog like any
other, but may create its resources only once you list them in `devstack.env`:

```bash
CRIDGE_RESOURCES="widgets.example.com"   # <plural>.<group>, space-separated
```

Then run `make openslice`. CRIDGE gets the same rights on these resources as on Blueprints, and
the same limit to the order namespaces; a cluster-scoped resource is refused everywhere.
Built-in Kubernetes kinds and Kolony's own kinds cannot be listed. Removing the setting removes
the access again, and `make test` checks it. CRIDGE publishes a CRD you install later without a
restart. It names the resources it creates itself (`cr` and an ID), so your operator should not
rely on the name in the service specification's resource.

Whoever can order your service acts through CRIDGE, so whatever your operator does with a
resource, an order can make it do. The devstack checks the fields of Blueprints only; your
operator has to refuse what orders must not ask for, such as privileged Pods or host paths.

### Helm charts through Argo CD

With `OPENSLICE=local`, `ARGOCD=on` installs Argo CD, so that orders can deploy Helm charts the
way the DO guide does: as an Argo CD `Application` that names a chart. Argo CD installs a chart
with its own rights, which reach the whole cluster, so the devstack limits orders to the order
namespaces, whoever places them, including HypO once the instance is peered:

- Charts come only from the repositories in `ARGOCD_REPOS` (space-separated); with none, no chart
  can be deployed.
- An Application must be in its order's namespace and in the Argo CD project `openslice`, and
  deploy into a namespace named like an order ID. It may not create namespaces.
- A chart may not hold cluster-scoped resources (CRDs, ClusterRoles, namespaces), RBAC objects,
  Ingresses, or Kolony's or Argo CD's own kinds.
- Pods in order namespaces must meet the Pod Security Standards' "baseline": no privileged
  containers, host namespaces, host paths or host ports, and no capabilities beyond baseline's,
  except those you allow (below). For a chart that asks for more, the Deployment is created but
  its Pods are refused (`kubectl -n <namespace> describe replicaset`).

So a service specification differs from the DO guide's example in three places: the
Application names no namespace (CRIDGE then creates it in the order's), its project is
`openslice` instead of `default`, and it has no `CreateNamespace=true`. As in the example, a
pre-provision LCM rule writes the order's ID into `spec.destination.namespace`, so the chart is
deployed next to its Application:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: my-chart
  finalizers: [resources-finalizer.argocd.argoproj.io]   # termination removes the chart too
spec:
  project: openslice
  destination:
    name: in-cluster
    namespace: "%s"                           # the order's ID, from the LCM rule
  source:
    repoURL: https://charts.example.com       # listed in ARGOCD_REPOS
    chart: my-chart
    targetRevision: 1.2.3
  syncPolicy:
    automated: {prune: true, selfHeal: true}
```

Set `_CR_CHECK_FIELD` to `status.health.status` and `_CR_CHECKVAL_AVAILABLE` to `Healthy`. Run
`make openslice` after changing `ARGOCD` or `ARGOCD_REPOS`. `ARGOCD=off` removes Argo CD again,
once no Applications are left. `make test` checks these limits and orders a test chart
(`ARGOCD_TEST_*` in `versions.env`) through OpenSlice and Argo CD, allowing its repository only
while it runs. `make status` shows how to open Argo CD's UI.

A chart in an OCI registry, such as the COP-PILOT Harbor that the DO guide uses, is named by the
registry's address and path without a scheme, in `ARGOCD_REPOS` and in the Application alike:

```yaml
  source:
    repoURL: registry.example.com/my-project   # also listed in ARGOCD_REPOS
    chart: my-chart
    targetRevision: 1.2.3
```

For a private registry, Argo CD needs credentials, which the devstack does not set up. Add them as
a repository Secret in the `argocd` namespace (for Harbor, the password is your CLI secret):

```bash
source .devstack/colonies.env
kubectl -n argocd create secret generic my-registry \
  --from-literal=url=registry.example.com/my-project \
  --from-literal=type=helm --from-literal=enableOCI=true \
  --from-literal=username=<user> --from-literal=password=<password>
kubectl -n argocd label secret my-registry argocd.argoproj.io/secret-type=repository
```

Its `url` must be the Application's `repoURL`. Without the Secret, Argo CD reports "invalid chart
URL format" for the Application. Orders cannot read the Secret, because CRIDGE and Pods in order
namespaces have no access to Secrets in `argocd` (see "What OpenSlice may do in your cluster").
The Secret lives in the cluster, so add it again after `make down` and `make up`.

Some charts need more than baseline allows, for example to handle network traffic themselves. Two
exceptions can be allowed, for every Pod in order namespaces:

```bash
ARGOCD_POD_CAPABILITIES="NET_ADMIN"   # capabilities beyond baseline's, space-separated
ARGOCD_POD_DEVICES="/dev/net/tun"     # host character devices, space-separated
```

`NET_ADMIN` lets a Pod configure its own network namespace (interfaces, routes, iptables), and
`/dev/net/tun` lets it create TUN interfaces there. A Pod mounts a device as a `hostPath` volume
of `type: CharDevice`; any other host path stays refused. Capabilities that reach the host, such
as `SYS_ADMIN` or `ALL`, cannot be listed, so a chart that sets `privileged: true` has to ask
for what it needs instead, such as `NET_ADMIN` and a device. Run `make openslice` after changing
either setting.

On a cluster that is yours alone, a chart may also need the host itself: a mobile core or a
radio stack that uses the host's network and ports, or runs privileged for its hardware. One
setting opens that, for every Pod in order namespaces:

```bash
ARGOCD_POD_HOST_ACCESS=network      # host network and host ports; default off
ARGOCD_POD_HOST_ACCESS=privileged   # also privileged containers and the host's PID and IPC namespaces
```

`make openslice` then warns at every start, because such a Pod owns the node and the
docker-reconciler's host with it. Keep it `off` on any cluster you share with others; use it on
your own development stack or on a project cluster you got from an order. Pods outside order
namespaces are not checked by this policy at all, so infrastructure you install yourself is
unaffected either way.

### Using catalog specs written for another cluster

A CR-based RFSS names its cluster in its resource specification and in the
`currentContextCluster`/`clusterMasterURL` characteristics. Ordering it deploys to *that*
cluster. To use such a spec on your devstack, clone it for your cluster:

```bash
make retarget SPEC="ColonyOS Blueprint Reconciler RFSS"
# -> "ColonyOS Blueprint Reconciler RFSS (cop1-yourname)", ready to bundle into a CFSS and order
```

## Catalogue as code

`catalog/` holds example catalogue entries: service specifications, LCM rules and
characteristics as files, applied with the helpers in `scripts/osl.sh` (bundles with
characteristics, LCM rules, inventory PATCHes, modify orders), to use as patterns for your own;
`catalog/README.md` has the conventions and the entries.
`make test-catalogue` runs their tests against the running OpenSlice, about half an hour in
all, and reports which passed:

- `scaling-policy` orders the scaling-policy entry and checks what day-2 changes do (about ten
  minutes);
- `scale-on-queue` closes its scaling loop with queued processes as the demand (about nine
  minutes);
- `burst-capacity` takes the loop past the cap with a burst bundle ordered by a rule at a second
  location (about twelve minutes). If no reconciler runs for that location (`BURST_LOCATION`,
  default `cloud`), the target starts one for the run.

```sh
make test-catalogue                         # OPENSLICE=local; for another OpenSlice set OSL_URL, OSL_USER, OSL_PASSWORD
make test-catalogue ONLY=scale-on-queue     # one or more of them
```

Each test is also a script of its own (`scripts/test-<name>.sh`), whose header lists its
settings, such as `KEEP=1` to leave what it ordered in place.

## Commands

| Command | Does |
|---|---|
| `make up` | create or update everything (idempotent) |
| `make test` | end-to-end tests; adds the OpenSlice order test when `OPENSLICE` is set |
| `make test-catalogue` | tests of the `catalog/` entries against OpenSlice, about half an hour |
| `make status` | what runs where, and the registered executors |
| `make kolony` | rebuild and redeploy Kolony after changing its source |
| `make colonies`, `make reconciler`, `make openslice` | redeploy one part; `make reconciler LOCATION=cloud` adds a reconciler for a second location |
| `make retarget SPEC=...` | clone an RFSS for this cluster |
| `make ziti-enroll JWT=...` | enroll an OpenZiti identity for `OSL_ICE_TRANSPORT=ziti` |
| `make peering-check` | check that a peer can log in and read the catalog at `OPENSLICE_URL` |
| `make checksums` | update `checksums.txt` after changing a tool version |
| `make stop` / `make start` | stop the stack, keeping everything / start it again as it was |
| `make down` / `make clean` | remove the stack / also remove keys, tools and image caches |

## Configuration

`versions.env` pins every version: k3s, ColonyOS, the reconciler, OpenSlice and the tools.
After changing a tool version there, run `make checksums` to fetch its checksums from the
upstream release into `checksums.txt`, and review the diff.
`devstack.env` (see `devstack.env.example`) holds your local settings. Variables set in the
environment override it.

The cluster pulls its images through pull-through caches, one container per registry
(`devstack-cache-*`, from `scripts/cache.sh`), which keep them in Docker volumes across
`make down`. They are shared by all devstacks on the machine, publish no ports, and k3s falls
back to the registry itself when one is down. A cluster made before the caches existed keeps
pulling directly until it is recreated. Set `IMAGE_CACHE=off` to do without them.

The k3d node, the reconciler and the caches run with Docker's `unless-stopped` restart policy,
so the stack comes back after a reboot if it was running before. Set `DEVSTACK_RESTART=no` to
keep it down until the next `make up`; that run applies the setting to the existing containers.
A stack stopped with `make stop` stays down under either setting.

Kolony is built from source so it always matches the ColonyOS version. `KOLONY_GIT` and
`KOLONY_REF` select the source, or set `KOLONY_SRC` to a local checkout. The devstack needs these
Kolony changes, which are not in upstream `main` yet, so it builds a commit of the `devstack`
branch of [nvt/kolony](https://github.com/nvt/kolony), pinned in `versions.env`. Set
`KOLONY_REF=devstack` to build the branch's latest commit instead:

- the `--default-credentials-secret` fallback (OpenSlice creates a namespace per order);
- the colony name on BlueprintDefinitions (the server rejected them before);
- no placeholder credentials Secret from the Helm chart;
- CRDs in the Helm chart in sync with the API.

## How the pieces reach each other

| From | ColonyOS | Kubernetes API |
|---|---|---|
| your shell | `localhost:50080` | `https://127.0.0.1:6550` |
| containers on the k3d network (reconciler, executors) | `k3d-<cluster>-server-0:30080` | `https://k3d-<cluster>-server-0:6443` |
| pods (Kolony, CRIDGE) | `colonies.colonyos.svc.cluster.local:80` | same as above (CRIDGE) |

Kolony reads ColonyOS credentials from `colonyos-credentials` in a CR's namespace. Blueprints and
ColonyProcesses elsewhere fall back to `kolony/colonyos-executor-credentials`, which has no colony
key, but only in namespaces labelled `org.etsi.osl`, as CRIDGE labels the namespaces it creates
for service orders. BlueprintDefinitions live in `kolony`, the only namespace with the colony key.
The reconciler holds the colony key too, so it registers and approves itself and the executors it
starts. No manual `colonies executor approve` is needed.

All keys are generated on first `make up` into `.devstack/identities.env` (mode 600, gitignored).
Nothing secret is committed. The local OpenSlice is reachable only from your machine unless you
publish it elsewhere with `OPENSLICE_URL` or `OPENSLICE_BIND`.

## Troubleshooting

- **`make up` fails at "ColonyOS is deployed but identities.env is gone"**: the cluster's
  database belongs to keys you deleted. Run `make down`, then `make up`.
- **Blueprint never syncs**: `kubectl -n kolony logs deploy/kolony-controller-manager`. Check that
  a BlueprintDefinition for its `spec.kind` is registered (`kubectl get blueprintdefinitions -A`).
- **No executor appears**: `docker logs devstack-<cluster>-reconciler`. The Blueprint's
  `locationName` must equal `LOCATION_NAME` (default `devstack`), or a location you started a
  second reconciler for with `make reconciler LOCATION=<name>` (container
  `devstack-<cluster>-reconciler-<name>`), which stands in for a cloud or another site.
- **OpenSlice order stays INITIAL**: orders placed through the API must be acknowledged
  (`PATCH serviceOrder {"state":"ACKNOWLEDGED"}`). The `OSL_AUTOACK_ORDER` role only applies to
  portal sessions.
- **CFSS service stays `reserved`**: CFSSs that are neither bundles nor `OSAUTOMATED` wait for a
  provider to start them by hand. Make the CFSS a bundle.
- **CRIDGE cannot reach the broker** (`ice`): check the tunnel pod
  (`kubectl -n openslice-bridge logs deploy/broker-tunnel`) and the broker credentials.
- **On Apple Silicon, `openslice-mysql-0` stays in `ImagePullBackOff` or the Artemis pod crash-loops with
  "Cannot initialize queue: Function not implemented"**: the chart's `mysql:5.7.43` has no arm64 image
  and Artemis's AIO journal does not work under emulation. The devstack handles both on arm64 nodes
  (an arm64 MySQL 5.7 build, `MYSQL_ARM64_IMAGE` in `versions.env`, and Artemis with `--nio`); an
  OpenSlice installed before this existed needs `make openslice` to pick it up. Give the Docker VM
  at least 12 GB for `OPENSLICE=local`.
- **OpenSlice is up but nothing happens: CRIDGE logs `Timeout occurred after 20000 millis` on
  `CATALOG.GET.RESOURCESPEC_BY_NAME_CATEGORY`, orders stay put, and the Artemis log says
  `AMQ222212: Disk Full! Blocking message production`**: the broker stops accepting messages when
  the disk is more than 90 % full. The devstack sets that limit to 100 % (`artemisMaxDiskUsage`
  in the chart values); an OpenSlice installed before this existed needs `make openslice`.
- **CRIDGE errors with `emulationMajor`**: the cluster's Kubernetes version is too new for
  CRIDGE's fabric8 client. Keep k3s at v1.31 or v1.32.
