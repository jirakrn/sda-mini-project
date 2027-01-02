# คู่มือรันระบบ เดโมทดสอบ Load Test, HA Failover และการดูผลบน Google Cloud (ภาษาไทย)

คู่มือนี้สรุปคำสั่งทั้งหมดสำหรับเปิดระบบ **Kubernetes V2 (GKE)**, ยิงโหลดพร้อมกัน 2 เครื่อง, ทดสอบ High Availability (ปิด Pod/Container/จำลองคลัสเตอร์ล่ม), กู้คืนระบบ, ดูกราฟบน Google Cloud Monitoring และปิดระบบประหยัดเงิน (FinOps)

*(รันทุกคำสั่งจากโฟลเดอร์หลักของโปรเจกต์ `sda-mini-project`)*

---

## 1. เปิดระบบ GKE V2 + Hybrid LB + 20 เซนเซอร์

### ขั้นตอนที่ 1: สร้าง GKE Cluster, Client VM #2 และ Cloud Monitoring
```bash
cp -n terraform-v2/terraform.tfvars.example terraform-v2/terraform.tfvars
# (ไม่บังคับ) ใส่อีเมลรับแจ้งเตือนลงไฟล์ local terraform-v2/terraform.tfvars:
# echo 'alert_notification_email = "your-email@example.com"' >> terraform-v2/terraform.tfvars
make v2-tf-init
make v2-apply
```
*(รอประมาณ 5–8 นาที จะได้คลัสเตอร์ `sda-iot-gke`, `sda-iot-client-vm`, Dashboard 12 กราฟ, 3 Alert Policies, GCS Backup Bucket และ Snapshot Schedule รายวัน)*

### ขั้นตอนที่ 2: Deploy ThingsBoard Microservices (17 Pods + 4 HPAs + CronJob Backup)
```bash
gcloud container clusters get-credentials sda-iot-gke \
  --zone=asia-southeast1-b \
  --project=sda-iot-240-229-042-098-135

GCP_PROJECT_ID=sda-iot-240-229-042-098-135 make k8s-deploy
```
*(สคริปต์จะรอจน `tb-router` พร้อม และ `service/tb-router-lb` ได้ Public IP อัตโนมัติ)*

### ขั้นตอนที่ 3: สลับโดเมน `https://iot.jirakornsukmee.com` เข้า GKE + ซิงก์ 20 เซนเซอร์
```bash
# 1) เปิด Hybrid LB ชี้เข้า GKE (พร้อมโหนดสำรองอัตโนมัติ + ซิงก์ 20 เซนเซอร์ + อัปเดต Cloud Function)
make v2-lb-enable

# หรือถ้า Proxmox พร้อม (ตอบ HTTP 200 ที่ iot2.jirakornsukmee.com) ให้แบ่งโหลด 80% GKE / 20% Proxmox:
# PROXMOX_HOST="iot2.jirakornsukmee.com" make v2-lb-enable

# 2) ตั้งค่ากฎแจ้งเตือนอุณหภูมิ > 35 C และแยกสิทธิ์ User 1 (RBAC)
TB_BASE_URL=https://iot.jirakornsukmee.com make setup-alarm
TB_CUSTOMER_PASSWORD="<รหัสผ่าน-user1>" TB_BASE_URL=https://iot.jirakornsukmee.com make setup-customers
```

เช็กว่าโดเมนชี้เข้า GKE จริง:
```bash
curl -sSI https://iot.jirakornsukmee.com/ | grep -iE '^(http/|x-upstream-addr)'
```
*(ต้องขึ้น `HTTP/2 200` และ `x-upstream-addr: <GKE_LB_IP>:80`)*

---

## 2. ทดสอบ Load Test พร้อมกัน 2 เครื่อง (Laptop + Client VM #2)

เปิด **3 แท็บ Terminal** เพื่อดันโหลด ~150–220 ข้อความ/วินาที และกระตุ้น Auto-Scaling ทั้ง 3 ชั้น:

### แท็บที่ 1 — ดู Kubernetes HPA ขยายตัวสดๆ
```bash
kubectl -n thingsboard get hpa -w
```
*จุดที่โชว์อาจารย์:* คอลัมน์ `TARGETS` พุ่งเกิน `60%` และคอลัมน์ `REPLICAS` ขยายเพิ่ม (`tb-http-transport`: `2 -> 6`, `tb-mqtt-transport`: `2 -> 4`)

### แท็บที่ 2 — ยิงโหลดจาก Client #1 (Laptop: 10 เซนเซอร์ ทุก 0.2 วินาที)
```bash
make edge-up
GCP_PROJECT_ID=sda-iot-240-229-042-098-135 EDGE_BRIDGE_BATCH_SIZE=25 make edge-bridge &
BRIDGE_PID=$!
sleep 2
TB_BASE_URL=https://iot.jirakornsukmee.com MQTT_HOST=127.0.0.1 MQTT_PORT=1884 MQTT_TOPIC=telemetry \
  pixi run --locked python -m simulator --devices 10 --interval 0.2 --count 600 --payload-format raw
kill $BRIDGE_PID 2>/dev/null || true
```

### แท็บที่ 3 — ยิงโหลดจาก Client #2 (`sda-iot-client-vm`: 20 เซนเซอร์ ทุก 0.2 วินาที)
```bash
gcloud compute ssh sda-iot-client-vm \
  --project=sda-iot-240-229-042-098-135 \
  --zone=asia-southeast1-b \
  --tunnel-through-iap \
  --command='set -euo pipefail
export PATH="$HOME/.pixi/bin:/usr/local/bin:$PATH"
if ! command -v pixi >/dev/null 2>&1; then curl -fsSL https://pixi.sh/install.sh | sh; fi
export PATH="$HOME/.pixi/bin:/usr/local/bin:$PATH"
sudo chown -R "$(id -un)" /opt/sda-mini-project
cd /opt/sda-mini-project
sudo make edge-up
pixi install --locked
GCP_PROJECT_ID=sda-iot-240-229-042-098-135 USE_GCE_METADATA=true EDGE_BRIDGE_BATCH_SIZE=25 \
  pixi run --locked python scripts/edge_bridge.py &
BRIDGE_PID=$!
sleep 2
TB_BASE_URL=https://iot.jirakornsukmee.com MQTT_HOST=127.0.0.1 MQTT_PORT=1884 MQTT_TOPIC=telemetry \
  pixi run --locked python -m simulator --devices 20 --interval 0.2 --count 600 --payload-format raw
kill $BRIDGE_PID 2>/dev/null || true'
```

### เสริม: ยิง MQTT ตรงเข้า GKE เพื่อดัน `tb-mqtt-transport-hpa` (`2 -> 4` Pods)
```bash
LB_IP=$(kubectl -n thingsboard get svc tb-router-lb -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
TB_BASE_URL=https://iot.jirakornsukmee.com MQTT_HOST="$LB_IP" MQTT_PORT=1883 \
  pixi run --locked python -m simulator --devices 15 --interval 0.1 --count 900
```

### เสริม: วัดค่า HTTP RPS และ Latency (p95) ด้วย Locust
```bash
pixi run --locked locust -f tests/load/locustfile.py --headless \
  -H https://iot.jirakornsukmee.com -u 50 -r 5 -t 1m --only-summary
```

---

## 3. ทดสอบ High Availability (HA), ปิด Container/Pod และวิธีกู้คืน

### เคส A: ลบ Pod กลางการยิงโหลด (Zero-Downtime Self-Healing)
```bash
TARGET_POD=$(kubectl -n thingsboard get pods -l app=tb-http-transport -o jsonpath='{.items[0].metadata.name}')
echo "กำลังลบ Pod: $TARGET_POD"
kubectl -n thingsboard delete pod "$TARGET_POD" --wait=false

# ยิงเช็กทันทีขณะลบ — ต้องยังได้ HTTP/2 200 (Zero Downtime)
curl -sSI https://iot.jirakornsukmee.com/ | head -n 5

# ดู Kubernetes สร้าง Pod ตัวใหม่ (รหัสท้าย 5 ตัวเปลี่ยนใหม่) ขึ้นมาแทนอัตโนมัติ
kubectl -n thingsboard get pods -l app=tb-http-transport -w
```

### เคส B: ลบฐานข้อมูล Pod / Container (ข้อมูล 20 เซนเซอร์ไม่หาย)
- **บน GKE (`postgres-0` ใช้ Persistent Volume 10 GiB):**
  ```bash
  kubectl -n thingsboard delete pod postgres-0 --wait=false
  kubectl -n thingsboard get pod postgres-0 -w
  ```
- **บน Docker Compose (Local / Proxmox):**
  ```bash
  PG_CID=$(docker compose ps -q postgres)
  docker kill -s SIGKILL "$PG_CID"
  sleep 5 && docker compose ps
  ```

### เคส C: จำลอง GKE ล่มทั้งคลัสเตอร์ (Hybrid Failover ไปโหนดสำรอง)
```bash
# 1) ปิด tb-router บน GKE เหลือ 0 ตัว
kubectl -n thingsboard scale deployment tb-router --replicas=0

# 2) ยิงเข้าโดเมนหลัก — Nginx จะสลับไปโหนดสำรองให้อัตโนมัติ (HTTP/2 200)
curl -sSI https://iot.jirakornsukmee.com/ | grep -iE '^(http/|x-upstream-addr)'

# 3) กู้ GKE กลับมา 2 ตัวตามเดิม
kubectl -n thingsboard scale deployment tb-router --replicas=2
kubectl -n thingsboard rollout status deployment/tb-router
```

### วิธีกู้คืนระบบเมื่อเกิดปัญหา (Recovery)
1. **กู้ Deployment ที่ค้าง / Restart วน:**
   ```bash
   kubectl -n thingsboard scale deployment tb-http-transport --replicas=2
   kubectl -n thingsboard rollout restart deployment/tb-http-transport
   ```
2. **กู้ฐานข้อมูล GKE PostgreSQL จากไฟล์ `.sql.gz` บน GCS:**
   ```bash
   BUCKET="sda-iot-240-229-042-098-135-sda-iot-v2-backups"
   mkdir -p backups
   LATEST_OBJ=$(gcloud storage ls "gs://${BUCKET}/thingsboard-gke-*.sql.gz" | sort | tail -n 1)
   gcloud storage cp "${LATEST_OBJ}" backups/latest-gke.sql.gz
   gzip -t backups/latest-gke.sql.gz

   kubectl -n thingsboard scale statefulset tb-node --replicas=0
   gunzip -c backups/latest-gke.sql.gz | kubectl -n thingsboard exec -i postgres-0 -- psql -U postgres -d thingsboard
   kubectl -n thingsboard scale statefulset tb-node --replicas=1
   kubectl -n thingsboard rollout status statefulset/tb-node --timeout=300s
   ```
3. **กู้ฐานข้อมูล Local / Proxmox Docker Compose:**
   ```bash
   BACKUP_FILE=backups/<ชื่อไฟล์>.sql.gz make restore-local
   ```
4. **กู้เครื่อง `sda-iot-vm` จาก GCE Disk Snapshot:**
   ```bash
   gcloud compute snapshots list --project=sda-iot-240-229-042-098-135
   gcloud compute disks create sda-iot-vm-recovered \
     --project=sda-iot-240-229-042-098-135 --zone=asia-southeast1-b \
     --source-snapshot=<SNAPSHOT_NAME>
   ```

---

## 4. วิธีเปิดดูและอธิบายกราฟบน Google Cloud Console

เปิดลิงก์ Dashboard 12 กราฟโดยตรง:
```bash
pixi run --locked terraform -chdir=terraform-v2 output monitoring_dashboard_url
```
ตั้งช่วงเวลาเป็น **Last 30 minutes** และเปิด **Auto-refresh** แล้วอธิบายตามลำดับ:

| กราฟที่ | หน้าที่ของกราฟ | สิ่งที่ชี้ให้อาจารย์ดูตอน Demo |
|---|---|---|
| **1** | ปริมาณข้อความ IoT เข้า Pub/Sub (`msg/s`) | เส้นฟ้าพุ่งขึ้น ~220 msg/s เมื่อยิงพร้อมกัน 2 เครื่อง |
| **2** | อัตราคำขอ HTTP เข้า GKE (`req/s`) | พื้นที่สีฟ้าคือ `HTTP 2xx OK` (~175 req/s) ยืนยันว่า GKE รับโหลดได้จริง |
| **3** | Scale ชั้น 1: Cloud Run (`0 -> 10`) | แท่งสีฟ้าขยายจาก 0 ถึง 10 เพื่อระบายคิว และลดกลับเป็น 0 เมื่อว่าง |
| **4** | Scale ชั้น 2: K8s HPA Active Pods (`2 -> 6`) | เส้นขั้นบันไดเด้งเพิ่มจำนวน Pod ของ `tb-http-transport` อัตโนมัติ |
| **5** | เกณฑ์ทริกเกอร์ HPA (เส้นประแดง `0.6 = 60%`) | เมื่อเส้น CPU ทะลุเส้นแดงเมื่อไหร่ กราฟ 4 จะเพิ่ม Pod ทันที |
| **6** | Scale ชั้น 3: CPU โหนด GKE (`1 -> 3` เครื่อง) | เห็น 3 เส้นสีของ Worker Node ที่ Cluster Autoscaler ขยายมารับโหลด |
| **7** | Server Latency (`p50` & `p95` ms) | วัดความเร็วในการตอบกลับของเซิร์ฟเวอร์ภายใต้โหลด |
| **8** | Queue Backlog (Pub/Sub ค้าง) | เห็นคิวช่วยรองรับโหลดช่วงพีค และลดกลับเป็น `0` เมื่อระบายเสร็จ |
| **9–11** | CPU / Network / RAM ราย Pod | แสดงชื่อ Pod จริง ใช้ชี้ตอนลบ Pod (เคส A) ว่าชื่อเก่าดับและชื่อใหม่ขึ้นแทน |
| **12** | CPU ของ `sda-iot-client-vm` | ยืนยันว่าเครื่อง Client #2 บน Cloud กำลังยิงโหลดอยู่จริง |

**หน้าอื่นที่ควรเปิดโชว์คู่กันบน Google Cloud Console:**
- **Monitoring -> Alerting:** โชว์ 3 Alert Policies (LB Health Check, Node CPU > 70%, Pub/Sub Backlog > 500) และช่องแจ้งเตือนทาง Email
- **Kubernetes Engine -> Clusters -> `sda-iot-gke`:** โชว์ Zonal Control Plane ฟรี (`฿0.00/เดือน`), 3 Nodes, 17 Pods และ CronJob `pg-backup-daily`
- **Compute Engine -> VM instances & Snapshots:** โชว์ 5 VMs และ Snapshot Schedule รายวัน (`sda-iot-daily-snapshot`, `sda-iot-v2-daily-snapshot`)
- **Cloud Storage -> Buckets:** โชว์ไฟล์ `.sql.gz` จาก `make k8s-backup` และ CronJob รายวัน (ลบอัตโนมัติหลัง 7 วัน)

---

## 5. Backup และปิดระบบหลังจบ Demo (FinOps ประหยัดเงิน)

```bash
# สำรองฐานข้อมูลก่อนปิดทุกครั้ง
make k8s-backup

# ปิดทุกอย่าง (ค่าใช้จ่าย idle = 0 บาท)
make edge-down
make v2-lb-restore
make gvm-down
make k8s-destroy
make v2-destroy
```
*(หากต้องการเปิด `https://iot.jirakornsukmee.com` ทิ้งไว้บน `sda-iot-vm` และลบเฉพาะ GKE ให้ข้ามคำสั่ง `make gvm-down`)*
