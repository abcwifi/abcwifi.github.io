mkdir -p /root/github-pack
H="https://raw.githubusercontent"
P="com/abcwifi/abcwifi.github.io/master/110116"

cat << EOF > /root/github-pack/install.sh
#!/bin/bash
set -e
RAW_URL="${H}.${P}"

if [ "\$EUID" -ne 0 ]; then
  echo "Harap jalankan sebagai root (sudo su)"
  exit 1
fi

read -rp "Masukkan Domain Anda (sudah pointing ke IP VPS ini): " DOMAIN
[ -z "\$DOMAIN" ] && echo "Domain kosong!" && exit 1

IP=\$(curl -s https://icanhazip.com)
mkdir -p /etc/xray /etc/stunnel /var/log/xray /var/www/html /var/run/stunnel4
echo "\$DOMAIN" > /etc/xray/domain

export DEBIAN_FRONTEND=noninteractive
apt update -y && apt upgrade -y
apt install -y curl wget unzip zip gzip openssl socat cron iptables iptables-persistent \
  nginx squid stunnel4 openvpn easy-rsa python3 psmisc uuid-runtime
ln -sf /usr/bin/python3 /usr/bin/python

grep -q "^Port 3223" /etc/ssh/sshd_config || echo "Port 3223" >> /etc/ssh/sshd_config
systemctl restart ssh || systemctl restart sshd

wget -O /usr/local/bin/badvpn-udpgw "\${RAW_URL}/badvpn-udpgw"
chmod +x /usr/local/bin/badvpn-udpgw

cat << 'SVCEOF' > /etc/systemd/system/badvpn.service
[Unit]
Description=BadVPN UDPGW
After=network.target
[Service]
Type=simple
ExecStart=/usr/local/bin/badvpn-udpgw --listen-addr 127.0.0.1:7300 --max-clients 1000 --max-connections-for-client 10
Restart=always
[Install]
WantedBy=multi-user.target
SVCEOF

systemctl stop nginx || true
curl https://acme.sh | sh -s email="admin@\${DOMAIN}"
/root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
/root/.acme.sh/acme.sh --issue -d "\$DOMAIN" --standalone -k ec-256 --force
/root/.acme.sh/acme.sh --install-cert -d "\$DOMAIN" \
  --fullchain-file /etc/xray/xray.crt \
  --key-file /etc/xray/xray.key --ecc
chmod 644 /etc/xray/xray.crt /etc/xray/xray.key
cat /etc/xray/xray.crt /etc/xray/xray.key > /etc/stunnel/stunnel.pem
chmod 600 /etc/stunnel/stunnel.pem

make-cadir /etc/openvpn/easy-rsa
cd /etc/openvpn/easy-rsa && ./easyrsa init-pki
EASYRSA_BATCH=1 ./easyrsa build-ca nopass
EASYRSA_BATCH=1 ./easyrsa gen-req server nopass
EASYRSA_BATCH=1 ./easyrsa sign-req server server
./easyrsa gen-dh
cp pki/ca.crt pki/issued/server.crt pki/private/server.key pki/dh.pem /etc/openvpn/server/
cd /root

cat << 'OVPNEOF' > /etc/openvpn/server/server.conf
port 1194
proto tcp
dev tun
ca /etc/openvpn/server/ca.crt
cert /etc/openvpn/server/server.crt
key /etc/openvpn/server/server.key
dh /etc/openvpn/server/dh.pem
verify-client-cert none
username-as-common-name
plugin /usr/lib/x86_64-linux-gnu/openvpn/plugins/openvpn-plugin-auth-pam.so login
server 10.8.0.0 255.255.255.0
ifconfig-pool-persist ipp.txt
push "redirect-gateway def1 bypass-dhcp"
push "dhcp-option DNS 8.8.8.8"
push "dhcp-option DNS 1.1.1.1"
keepalive 10 120
cipher AES-256-CBC
persist-key
persist-tun
verb 3
OVPNEOF

cat << CLIEOF > /var/www/html/client.ovpn
client
dev tun
proto tcp
remote \${IP} 1194
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
auth-user-pass
cipher AES-256-CBC
verb 3
<ca>
\$(cat /etc/openvpn/server/ca.crt)
</ca>
CLIEOF

cat << 'SQEOF' > /etc/squid/squid.conf
http_port 127.0.0.1:8080
acl localnet src 127.0.0.1/32
http_access allow localnet
http_access deny all
access_log none
cache deny all
SQEOF

wget -O /usr/local/bin/ohpserver "\${RAW_URL}/ohpserver"
chmod +x /usr/local/bin/ohpserver

cat << 'OHPEOF' > /etc/systemd/system/openvpn-ohp.service
[Unit]
Description=OpenVPN OHP Service
After=network.target
[Service]
Type=simple
ExecStart=/usr/local/bin/ohpserver -port 8087 -proxy 127.0.0.1:8080 -tunnel 127.0.0.1:1194
Restart=always
[Install]
WantedBy=multi-user.target
OHPEOF

wget -O /usr/local/bin/xray.gz "\${RAW_URL}/xray.gz"
gunzip -f /usr/local/bin/xray.gz && chmod +x /usr/local/bin/xray
chown -R nobody:nogroup /var/log/xray /etc/xray && chmod -R 777 /var/log/xray
EOF
cat << 'EOF' >> /root/github-pack/install.sh
DEFAULT_UUID=$(uuidgen)
cat << XRAYEOF > /etc/xray/config.json
{
  "log": { "access": "/var/log/xray/access.log", "error": "/var/log/xray/error.log", "loglevel": "warning" },
  "inbounds": [
    { "port": 14016, "listen": "127.0.0.1", "protocol": "vless", "settings": { "clients": [ { "id": "${DEFAULT_UUID}", "email": "admin@vless" } ], "decryption": "none" }, "streamSettings": { "network": "ws", "security": "none", "wsSettings": { "path": "/vless" } } },
    { "port": 23456, "listen": "127.0.0.1", "protocol": "vmess", "settings": { "clients": [ { "id": "${DEFAULT_UUID}", "alterId": 0, "email": "admin@vmess" } ] }, "streamSettings": { "network": "ws", "security": "none", "wsSettings": { "path": "/vmess" } } },
    { "port": 25432, "listen": "127.0.0.1", "protocol": "trojan", "settings": { "clients": [ { "password": "${DEFAULT_UUID}", "email": "admin@trojan" } ] }, "streamSettings": { "network": "ws", "security": "none", "wsSettings": { "path": "/trojan-ws" } } }
  ],
  "outbounds": [ { "protocol": "freedom", "tag": "direct" }, { "protocol": "blackhole", "tag": "blocked" } ]
}
XRAYEOF

cat << 'XSVCEOF' > /etc/systemd/system/xray.service
[Unit]
Description=Xray Service
After=network.target
[Service]
User=nobody
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ExecStart=/usr/local/bin/xray run -config /etc/xray/config.json
Restart=on-failure
[Install]
WantedBy=multi-user.target
XSVCEOF

chmod 777 /var/run/stunnel4
cat << 'STEOF' > /etc/stunnel/stunnel.conf
pid = /var/run/stunnel4/stunnel.pid
cert = /etc/stunnel/stunnel.pem
client = no
[openssh]
accept = 444
connect = 127.0.0.1:3223
[openvpn]
accept = 442
connect = 127.0.0.1:1194
STEOF
sed -i 's/ENABLED=0/ENABLED=1/g' /etc/default/stunnel4 2>/dev/null || true

cat << 'WSEOF' > /usr/local/bin/ws-stunnel
#!/usr/bin/env python3
import socket, threading, select, sys
LISTENING_PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 700
DEFAULT_HOST = '127.0.0.1:3223'
RESPONSE = b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n"
def handle_client(client):
    try:
        if not client.recv(4096): client.close(); return
        host, port = DEFAULT_HOST.split(':')
        target = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        target.connect((host, int(port)))
        client.sendall(RESPONSE)
        sockets = [client, target]
        while True:
            r, _, e = select.select(sockets, [], sockets, 60)
            if e or not r: break
            for s in r:
                buf = s.recv(8192)
                if not buf: raise Exception()
                (target if s is client else client).sendall(buf)
    except Exception: pass
    finally:
        try: client.close(); target.close()
        except Exception: pass
srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(('0.0.0.0', LISTENING_PORT))
srv.listen(128)
while True:
    c, _ = srv.accept()
    threading.Thread(target=handle_client, args=(c,), daemon=True).start()
WSEOF
chmod +x /usr/local/bin/ws-stunnel

cat << 'WSSVCEOF' > /etc/systemd/system/ws-stunnel.service
[Unit]
Description=SSH Over Websocket
After=network.target
[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/bin/ws-stunnel 700
Restart=always
[Install]
WantedBy=multi-user.target
WSSVCEOF

rm -f /etc/nginx/sites-enabled/default
cat << NGXEOF > /etc/nginx/conf.d/xray.conf
server {
    listen 80;
    listen 443 ssl;
    server_name ${DOMAIN};
    ssl_certificate /etc/xray/xray.crt;
    ssl_certificate_key /etc/xray/xray.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    location /vless { proxy_redirect off; proxy_pass http://127.0.0.1:14016; proxy_http_version 1.1; proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host; }
    location /vmess { proxy_redirect off; proxy_pass http://127.0.0.1:23456; proxy_http_version 1.1; proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host; }
    location /trojan-ws { proxy_redirect off; proxy_pass http://127.0.0.1:25432; proxy_http_version 1.1; proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host; }
    location /client.ovpn { root /var/www/html; }
    location / { proxy_redirect off; proxy_pass http://127.0.0.1:700; proxy_http_version 1.1; proxy_set_header Upgrade \$http_upgrade; proxy_set_header Connection "upgrade"; proxy_set_header Host \$host; }
}
NGXEOF

echo "net.ipv4.ip_forward=1" > /etc/sysctl.d/99-vpn.conf && sysctl --system
IFACE=$(ip -4 route ls | grep default | grep -Po '(?<=dev )(\S+)' | head -1)
iptables -t nat -A POSTROUTING -s 10.8.0.0/24 -o "$IFACE" -j MASQUERADE
netfilter-persistent save

cat << 'MNUEOF' > /usr/local/bin/menu
#!/bin/bash
DOMAIN=$(cat /etc/xray/domain)
IP=$(curl -s https://icanhazip.com)
clear
echo "=== VPS VPN PANEL ($DOMAIN) ==="
echo "1. Buat Akun SSH & OpenVPN"
echo "2. Buat Akun Trojan-WS"
echo "3. Buat Akun Vmess-WS"
echo "4. Buat Akun Vless-WS"
echo "5. Cek Status Layanan"
read -rp "Pilih [1-5]: " opt
case $opt in
  1) read -rp "User: " u; read -rp "Pass: " p; read -rp "Hari: " d; exp=$(date -d "+$d days" +"%Y-%m-%d"); useradd --badname -e "$exp" -s /bin/false -M "$u"; echo "$u:$p" | chpasswd; echo "OK! User: $u | Pass: $p | Exp: $exp | OVPN: http://$IP/client.ovpn" ;;
  2) read -rp "Nama: " user; uuid=$(uuidgen); python3 -c "import json; d=json.load(open('/etc/xray/config.json')); d['inbounds'][2]['settings']['clients'].append({'password':'$uuid','email':'$user'}); json.dump(d,open('/etc/xray/config.json','w'),indent=2)"; systemctl restart xray; echo "trojan://${uuid}@${DOMAIN}:443?path=%2Ftrojan-ws&security=tls&host=${DOMAIN}&type=ws&sni=${DOMAIN}#${user}" ;;
  3) read -rp "Nama: " user; uuid=$(uuidgen); python3 -c "import json; d=json.load(open('/etc/xray/config.json')); d['inbounds'][1]['settings']['clients'].append({'id':'$uuid','alterId':0,'email':'$user'}); json.dump(d,open('/etc/xray/config.json','w'),indent=2)"; systemctl restart xray; j="{\"v\":\"2\",\"ps\":\"${user}\",\"add\":\"${DOMAIN}\",\"port\":\"443\",\"id\":\"${uuid}\",\"aid\":\"0\",\"net\":\"ws\",\"path\":\"/vmess\",\"type\":\"none\",\"host\":\"${DOMAIN}\",\"tls\":\"tls\"}"; echo "vmess://$(echo -n "$j" | base64 -w 0)" ;;
  4) read -rp "Nama: " user; uuid=$(uuidgen); python3 -c "import json; d=json.load(open('/etc/xray/config.json')); d['inbounds'][0]['settings']['clients'].append({'id':'$uuid','email':'$user'}); json.dump(d,open('/etc/xray/config.json','w'),indent=2)"; systemctl restart xray; echo "vless://${uuid}@${DOMAIN}:443?path=%2Fvless&security=tls&encryption=none&host=${DOMAIN}&type=ws&sni=${DOMAIN}#${user}" ;;
  5) systemctl status openvpn-server@server openvpn-ohp squid xray nginx stunnel4 ws-stunnel badvpn --no-pager | grep -E "●|Active:" ;;
esac
MNUEOF
chmod +x /usr/local/bin/menu

systemctl daemon-reload
systemctl enable --now badvpn openvpn-server@server squid openvpn-ohp xray stunnel4 ws-stunnel nginx
systemctl restart badvpn openvpn-server@server squid openvpn-ohp xray stunnel4 ws-stunnel nginx
echo "SELESAI! Ketik 'menu' untuk mulai. Download OpenVPN: http://${IP}/client.ovpn"
EOF

cp /usr/local/bin/ohpserver $(which badvpn-udpgw) /root/github-pack/
gzip -c /usr/local/bin/xray > /root/github-pack/xray.gz
cd /root/github-pack && zip -r /root/paket-github-110116.zip . && ls -lh /root/paket-github-110116.zip
