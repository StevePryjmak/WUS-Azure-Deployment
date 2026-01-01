set -euxo pipefail

cd spring-petclinic-cloud/

kubectl apply -f k8s/init-namespace

kubectl apply -f k8s/init-services

kubectl create secret generic customers-db-mysql \
  --from-literal=mysql-root-password=yourStrongPassword \
  -n spring-petclinic
kubectl create secret generic vets-db-mysql \
  --from-literal=mysql-root-password=yourStrongPassword \
  -n spring-petclinic
kubectl create secret generic visits-db-mysql \
  --from-literal=mysql-root-password=yourStrongPassword \
  -n spring-petclinic


for db in vets customers visits; do
  kubectl apply -f k8s/mysql/${db}-db-deployment.yaml
  kubectl apply -f k8s/mysql/${db}-db-service.yaml
done

export REPOSITORY_PREFIX=springcommunity
envsubst < k8s/customers-service-deployment.yaml | kubectl apply -f -
envsubst < k8s/vets-service-deployment.yaml | kubectl apply -f - 
envsubst < k8s/visits-service-deployment.yaml | kubectl apply -f -

./scripts/deployToKubernetes.sh

kubectl delete deployment wavefront-proxy -n spring-petclinic

sleep 120

kubectl get svc -n spring-petclinic

kubectl get pods --all-namespaces

kubectl get svc -n spring-petclinic api-gateway
