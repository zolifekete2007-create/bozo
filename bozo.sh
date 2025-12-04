#!/usr/bin/env bash

# ====== Egyszerű monokróm színek ======
WHITE='\033[1;37m'
GRAY='\033[0;37m'
NC='\033[0m'

CHECK="${WHITE}[OK]${NC}"
CROSS="${WHITE}[ERR]${NC}"

set -e
export DEBIAN_FRONTEND=noninteractive

TOTAL_STEPS=0
CURRENT_STEP=0

step() {
  CURRENT_STEP=$((CURRENT_STEP + 1))
  echo -e "${WHITE}[${CURRENT_STEP}/${TOTAL_STEPS}]${NC} $1"
}

spinner() {
  local pid=$1
  local spin='-\|/'
  local i=0
  echo -ne " "
  while kill -0 "$pid" 2>/dev/null; do
    i=$(( (i+1 ) %4 ))
    printf "\b${spin:$i:1}"
    sleep 0.1
  done
  echo -ne "\b"
}

run_with_spinner() {
  local desc="$1"
  shift
  step "$desc"
  set +e
  "$@" &>/tmp/vincs_install_step.log &
  local pid=$!
  spinner "$pid"
  wait "$pid"
  local rc=$?
  set -e
  if [[ $rc -ne 0 ]]; then
    echo -e "\n${CROSS} Hiba: $desc"
    sed -e 's/^/  /' /tmp/vincs_install_step.log || true
    exit $rc
  fi
  echo -e "${CHECK} $desc kész."
}

msg()  { echo -e "${GRAY}[*]${NC} $1"; }


# ====== Címlap ======
echo -e "${WHITE}"
echo '==============================================='
echo '       Node-RED + Apache + MariaDB + MQTT'
echo '==============================================='
echo -e "${NC}"


# ====== Root ellenőrzés ======
if [[ $EUID -ne 0 ]]; then
  echo -e "${CROSS} Ezt a scriptet rootként kell futtatni!"
  exit 1
fi

TIMESTAMP=$(date +%Y%m%d-%H%M%S)
LOGFILE="/var/log/vincseszter-$TIMESTAMP.log"
exec > >(tee -a "$LOGFILE") 2>&1

IP_ADDR=$(hostname -I | awk '{print $1}')
[ -z "$IP_ADDR" ] && $IP_ADDR="szerver-ip"


# ====== Egyszerűsített menü ======
INSTALL_NODE_RED=0
INSTALL_LAMP=0
INSTALL_MQTT=0
INSTALL_MC=0
INSTALL_NMON=0

echo -e "${WHITE}Mit szeretnél telepíteni?${NC}"
echo " 0 - Mindent"
echo " 1 - Node-RED"
echo " 2 - Apache + MariaDB + phpMyAdmin"
echo " 3 - MQTT (Mosquitto)"
echo " 4 - mc"
echo " 5 - nmon"
echo

read -rp "Opciók (pl.: 0 vagy 1 3): " CHOICES </dev/tty

if echo "$CHOICES" | grep -qw 0; then
  INSTALL_NODE_RED=1
  INSTALL_LAMP=1
  INSTALL_MQTT=1
  INSTALL_MC=1
  INSTALL_NMON=1
fi

for c in $CHOICES; do
  case "$c" in
    1) INSTALL_NODE_RED=1;;
    2) INSTALL_LAMP=1;;
    3) INSTALL_MQTT=1;;
    4) INSTALL_MC=1;;
    5) INSTALL_NMON=1;;
  esac
done

TOTAL_STEPS=2
[[ $INSTALL_NODE_RED -eq 1 ]] && TOTAL_STEPS=$((TOTAL_STEPS + 2))
[[ $INSTALL_LAMP -eq 1     ]] && TOTAL_STEPS=$((TOTAL_STEPS + 4))
[[ $INSTALL_MQTT -eq 1     ]] && TOTAL_STEPS=$((TOTAL_STEPS + 1))
[[ $INSTALL_MC -eq 1       ]] && TOTAL_STEPS=$((TOTAL_STEPS + 1))
[[ $INSTALL_NMON -eq 1     ]] && TOTAL_STEPS=$((TOTAL_STEPS + 1))


# ====== Alap frissítés ======
run_with_spinner "Rendszer frissítése" \
  bash -c "apt-get update -y && apt-get upgrade -y"

run_with_spinner "Alap csomagok telepítése" \
  apt-get install -y curl wget unzip ca-certificates


# ====== Node-RED ======
if [[ $INSTALL_NODE_RED -eq 1 ]]; then
  msg "Node-RED telepítés…"
  if command -v node >/dev/null && command -v npm >/dev/null; then

    run_with_spinner "Node-RED telepítése" npm install -g --unsafe-perm node-red

    cat >/etc/systemd/system/node-red.service <<EOF
[Unit]
Description=Node-RED
After=network.target
[Service]
Type=simple
User=root
ExecStart=/usr/bin/env node-red
Restart=on-failure
[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable --now node-red

  else
    msg "Node.js + npm nem található, Node-RED kihagyva."
  fi
fi


# ====== Apache2 + MariaDB + phpMyAdmin ======
if [[ $INSTALL_LAMP -eq 1 ]]; then

  run_with_spinner "LAMP telepítése" \
    apt-get install -y apache2 mariadb-server php libapache2-mod-php php-mysql php-mbstring php-zip php-json php-curl

  systemctl enable apache2 mariadb
  systemctl start  apache2 mariadb

  mysql -u root <<EOF
CREATE USER IF NOT EXISTS 'user'@'localhost' IDENTIFIED BY 'user123';
GRANT ALL PRIVILEGES ON *.* TO 'user'@'localhost';
FLUSH PRIVILEGES;
EOF

  cd /tmp
  wget -q -O pma.zip https://www.phpmyadmin.net/downloads/phpMyAdmin-latest-all-languages.zip
  unzip -q pma.zip
  rm -rf /usr/share/phpmyadmin
  mv phpMyAdmin-* /usr/share/phpmyadmin

  cat >/etc/apache2/conf-available/phpmyadmin.conf <<EOF
Alias /phpmyadmin /usr/share/phpmyadmin
<Directory /usr/share/phpmyadmin>
  Require all granted
</Directory>
EOF

  a2enconf phpmyadmin
  systemctl reload apache2
fi


# ====== MQTT ======
if [[ $INSTALL_MQTT -eq 1 ]]; then
  run_with_spinner "Mosquitto telepítése" \
    apt-get install -y mosquitto mosquitto-clients

  systemctl enable --now mosquitto
fi


# ====== mc ======
if [[ $INSTALL_MC -eq 1 ]]; then
  run_with_spinner "mc telepítése" apt-get install -y mc
fi

# ====== nmon ======
if [[ $INSTALL_NMON -eq 1 ]]; then
  run_with_spinner "nmon telepítése" apt-get install -y nmon
fi


# ====== Egyszerű összegzés ======
echo -e "\n${WHITE}Telepítés befejezve.${NC}"
echo "Log: $LOGFILE"
echo

[[ $INSTALL_NODE_RED -eq 1 ]] && echo "Node-RED:      http://$IP_ADDR:1880"
[[ $INSTALL_LAMP -eq 1     ]] && echo "phpMyAdmin:    http://$IP_ADDR/phpmyadmin"
[[ $INSTALL_MQTT -eq 1     ]] && echo "MQTT:          $IP_ADDR:1883"
[[ $INSTALL_MC -eq 1       ]] && echo "mc:            parancs: mc"
[[ $INSTALL_NMON -eq 1     ]] && echo "nmon:          parancs: nmon"

echo
