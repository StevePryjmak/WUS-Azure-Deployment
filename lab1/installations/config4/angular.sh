git clone https://github.com/spring-petclinic/spring-petclinic-angular.git /home/azureuser/spring-petclinic-angular || true
bash -s <<'EOF'
set -euo pipefail
TARGET_DIR=/home/azureuser/spring-petclinic-angular
LOG=/tmp/petclinic_angular_deploy.log

# Log everything
exec > >(tee -a "$LOG") 2>&1
set -x

# Clone or update repo
if [ -d "$TARGET_DIR" ]; then
    cd "$TARGET_DIR"
    git pull || true
else
    mkdir -p /home/azureuser
    git clone https://github.com/spring-petclinic/spring-petclinic-angular.git "$TARGET_DIR"
    cd "$TARGET_DIR"
fi

# Fix ownership
sudo chown -R azureuser:azureuser "$TARGET_DIR"
EOF

sudo apt-get update -y
sudo apt-get remove -y nodejs libnode-dev || true
sudo apt-get autoremove -y || true
curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
sudo apt-get install -y nodejs build-essential

cat > /home/azureuser/spring-petclinic-angular/src/environments/environment.prod.ts <<'EOF'
export const environment = {
    production: true,
    REST_API_URL: '/petclinic/api/'
};
EOF


cd /home/azureuser/spring-petclinic-angular &&
npm install --legacy-peer-deps &&
npm install -g @angular/cli &&
rm -rf dist/ &&
npx ng build --configuration production