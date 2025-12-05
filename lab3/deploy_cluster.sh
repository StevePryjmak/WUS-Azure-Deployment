#!/bin/bash

az login

az group create --name petclinic-rg --location francecentral

az aks create \
    --resource-group petclinic-rg \
    --name petclinic-aks \
    --node-vm-size Standard_B2s \
    --node-count 2 \
    --enable-addons monitoring \
    --generate-ssh-keys

az aks enable-addons --addons monitoring \
    --resource-group petclinic-rg \
    --name wusCluster

az aks get-credentials \
    --resource-group petclinic-rg \
    --name petclinic-aks

kubectl get nodes