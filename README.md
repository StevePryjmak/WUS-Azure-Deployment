# Spring Petclinic - Azure Cloud Infrastructure & Deployment (WUS)

This repository contains the laboratory projects for the **"Wdrażanie i utrzymanie systemów IT" (Deployment and Maintenance of IT Systems)** course @ Warsaw University of Technology. 

The project demonstrates the evolution of infrastructure deployment and configuration management on **Microsoft Azure**, progressing from rudimentary Bash scripting to modern Infrastructure as Code (Terraform/Ansible) and finally to cloud-native container orchestration (Kubernetes/AKS).

## Repository Structure & Progression

### Lab 1: Azure IaaS Deployment via Bash Scripts (`/lab1`)
**Goal:** Automated deployment of the Spring Petclinic application (Angular frontend, Spring Boot REST backend, MySQL database) on bare Azure Virtual Machines without containerization.
* **Key Achievements:**
  * Designed a secure network architecture placing the backend application server and MySQL database in an internal subnet, exposing only the web server and load balancer to the public internet.
  * Implemented automated environment provisioning, dependency installation, and service configuration using parameterized Bash scripts.
  * Supported complex deployment topologies, including NGINX load balancing and MySQL Master-Slave replication.

### Lab 2: Infrastructure as Code (Terraform & Ansible) (`/lab2`)
**Goal:** Modernizing the deployment pipeline by utilizing industry-standard IaC and Configuration Management tools.
* **Key Achievements:**
  * **Terraform:** Authored declarative configuration files to provision the underlying Azure infrastructure (Virtual Machines, networking rules, subnets).
  * **Ansible:** Developed Ansible playbooks to automate the installation, configuration, and deployment of the Spring Petclinic stack across the provisioned Azure nodes.
  * Ensured modularity to support both single-node deployments and distributed, multi-VM architectures.

### Lab 3: Cloud-Native Deployment on Azure Kubernetes Service (`/lab3`)
**Goal:** Deploying the microservices-based Spring Petclinic Cloud architecture using Kubernetes.
* **Key Achievements:**
  * Provisioned an Azure Kubernetes Service (AKS) cluster utilizing multiple worker nodes for redundancy.
  * Deployed core microservices (`customers-service`, `vets-service`, `visits-service`), ensuring high availability by running multiple Pods per service, distributed strictly across different worker nodes.
  * Managed database deployments directly within the Kubernetes cluster Pods.

---
*Developed as part of the WUS coursework at WUT.*