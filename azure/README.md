# Azure Databricks infrastructure with Terraform

## Project goals

Learn how to deploy and adapt the Databricks Security Reference Architecture on Azure using Terraform, including private connectivity, network controls, managed identities, customer-managed encryption keys and reusable storage configuration.

The original motivation was a cryptocurrency streaming and medallion architecture project. That workload is now being developed separately; this repository focuses on the Databricks infrastructure and its architecture independently of any particular data pipeline.

## Source and reference architecture

The starting point is the official [Databricks Security Reference Architecture (SRA) Terraform repository](https://github.com/databricks/terraform-databricks-sra), specifically its [Azure implementation](https://github.com/databricks/terraform-databricks-sra/tree/main/azure). The [SRA documentation](https://databricks.github.io/terraform-databricks-sra/) explains the reference architecture and deployment options.

## Progress so far

- Deployed the original infrastructure and investigated how its Azure and Databricks resources fit together.
- Removed the hub firewall configuration and its dependent routes, IP group, subnet, variables and outputs, while preserving the shared networking module.
- Successfully validated, planned and applied the configuration without Azure Firewall.
- Added a spoke NAT gateway, a Standard static public IP and associations to both Databricks compute subnets in [spoke.tf](spoke.tf).
- Added configurable classic development compute in the spoke workspace, including idle auto-termination and an explicit VM type override after encountering Azure quota limits.
- Kept firewall removal and NAT addition in separate Git commits.


## Architecture decisions

### Replace hub Azure Firewall with spoke NAT Gateway

Azure Firewall is too expensive for this project's needs. The replacement uses a NAT gateway and Standard static public IP in the spoke, associated with both Databricks compute subnets. This provides cheaper outbound connectivity, with the trade-off of losing the firewall's destination filtering. The firewall route table is no longer needed.

### Configurable storage accounts, containers and catalogs

The storage configuration supports multiple container/catalog pairs within one ADLS Gen2 account, or separate accounts when independent infrastructure controls are needed. Unity Catalog governs access to the data. Container and catalog names are configurable so the module can serve different workloads.

### Retain the remaining hub services

Key Vault and customer-managed keys remain from the reference architecture because untangling their dependencies is not currently a priority. The hub's serverless browser-authentication workspace and private endpoint remain because the current private authentication setup needs them.

A future deployment in an organisation with compatible shared services could omit the project-owned hub and deploy only `rg-sra` and the Databricks-managed resource group. This would reuse those dependencies elsewhere, rather than eliminate them.

### Classic development compute

The regular spoke workspace has a Terraform-defined cluster with Standard access mode for Unity Catalog, one driver and one worker, and 20-minute idle auto-termination. Worker count is fixed; autoscaling is not enabled. The runtime defaults to the latest workspace-supported LTS release. Settings are exposed through `classic_compute` in [variables.tf](variables.tf), with overrides in [terraform.tfvars](terraform.tfvars).

The current override selects `Standard_D4ds_v6`: each VM has four vCPUs and 16 GB RAM, so the driver and worker require eight vCPUs in total. This is separate from the hub's serverless-only browser-authentication workspace. Terminating the cluster stops its compute while retaining its configuration and persisted storage data; storage and other infrastructure can continue to incur charges.

### Shared foundation before independent spokes

The reference deployment currently places the catalog's storage account and container in the spoke resource group. For this project's intended design, shared catalog storage should live in the hub, where multiple spokes can use it without tying its existence to one workload. The hub and shared services would be deployed first, followed by independent spokes. This requires changing the standard Terraform configuration to manage the hub and spokes separately and pass shared-resource details between them. This is planned, not implemented.

## Discoveries along the way

### Supported VM types still need Azure quota

The initial automatic node lookup selected `Standard_D4as_v5`, but this subscription had zero DASv5-family vCPU quota in UK South. Switching to the explicit `Standard_D4ds_v6` override selected a Databricks-supported family with enough quota. Both regional and VM-family quotas must accommodate the driver and workers; quota does not guarantee live capacity.

The zero allowance was a starting subscription limit for that VM family in the UK South region, not evidence that Azure had run out of servers or would never grant access. Quotas control permitted usage; capacity is the hardware available when a deployment runs. Requesting a quota increase was one option, but choosing an eligible VM family with sufficient existing quota avoided that step. The cluster needed eight vCPUs across its driver and worker, which fitted the regional limit but exceeded the original family's zero allowance.

Runtime and node-type lookups must wait for workspace creation and admin setup, so both data sources explicitly depend on the workspace module. Terraform also waits for a cluster to reach `RUNNING`; seeing it in the UI while it reports “Starting Spark” does not mean creation has finished.

### NAT and firewall placement work differently

A firewall or forwarding appliance can receive routed traffic from a peered VNet. NAT Gateway cannot directly serve workloads across peering; it serves associated subnets within one VNet. Centralising NAT in the hub would require an intermediary forwarding/SNAT appliance or proxy. Direct spoke NAT uses the default internet route; a default route to an appliance would override it.

References: [NAT network design](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-gateway-design) and [FAQ](https://learn.microsoft.com/en-us/azure/nat-gateway/faq).

### Containers separate data; accounts separate infrastructure controls

Containers can have different permissions and lifecycle rules, but share account-level networking, redundancy and throughput limits. Separate accounts are useful when those infrastructure requirements differ between datasets or workloads.

### Existing environments need integration with shared infrastructure

- **Reuse existing services:** The SRA is simplest to deploy into a fresh environment, but supports existing infrastructure. Supply shared metastore, network, egress, storage and DNS IDs through inputs or `data` sources; import resources only if this Terraform state should manage them. Disable duplicate creation and keep ownership in one state. [Terraform import guidance](https://developer.hashicorp.com/terraform/language/import).
- **Plan addresses:** Peered VNets must have non-overlapping CIDRs. Check connected networks and allow subnet capacity for compute, private endpoints and growth. This project's hub (`10.100.0.0/16`) and spoke (`10.101.0.0/16`) do not overlap.
- **Separate permissions from connectivity:** Unity Catalog and Azure identities govern storage access; routing, private endpoints, DNS and, for serverless, NCC connectivity provide the network path. Both are needed. [Storage access guidance](https://learn.microsoft.com/en-us/azure/databricks/getting-started/connect-to-azure-storage).
