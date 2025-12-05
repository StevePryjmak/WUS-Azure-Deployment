set -euxo pipefail

az login

az group delete --name petclinic-rg --y

az group delete --name NetworkWatcherRG --y
