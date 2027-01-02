#import "report_template.typ": *

#show: assignment_report.with(
  assignment_no: none,
  title:         "รายงานโครงงานย่อย: แพลตฟอร์ม IoT แบบ Hybrid Cloud (Kubernetes V2)",
  subtitle:      none,
  course_code:   "240-229",
  course_name:   "Software Defined Architecture",
  department:    "ภาควิชาวิศวกรรมคอมพิวเตอร์",
  faculty:       "คณะวิศวกรรมศาสตร์",
  university:    "มหาวิทยาลัยสงขลานครินทร์",
  logo:          "Logo_COE.png",
  authors: (
    (name: "นายจิรกร สุขมี",         id: "6810110042", sec: "02"),
    (name: "นายณัฐพัชร์ ปิยกาญจน์",    id: "6810110098", sec: "02"),
    (name: "นายธนพิพัฒน์ จันทร์สุวรรณ์", id: "6810110135", sec: "02"),
  ),
  instructor:    none,
  date:          none,
  toc:           true,
  toc_depth:     2,
  font_family:   ("Inria Sans", "Sarabun", "Thonburi"),
)

// ไทยไม่เว้นวรรคระหว่างคำ justify ทำให้ช่องไฟถ่าง ใช้ชิดซ้ายแทน
#set par(justify: false, leading: 0.72em)
#show figure.where(kind: table): set block(breakable: true)

// กล่องเว้นที่รูปภาพที่ต้องแคปเพิ่มภายหลัง
#let img_placeholder(filename, desc) = {
  block(
    width: 100%,
    height: 4.5cm,
    stroke: (paint: rgb("#888888"), thickness: 0.8pt, dash: "dashed"),
    fill: rgb("#fafafa"),
    radius: 3pt,
    inset: 12pt,
  )[
    #align(center + horizon)[
      #text(weight: "bold", size: 10pt, fill: rgb("#333333"))[พื้นที่ใส่รูป: #raw(filename)]
      #v(5pt)
      #text(size: 9pt, fill: rgb("#555555"))[#desc]
    ]
  ]
}

// =============================================================================
// บทที่ 1
// =============================================================================
= ภาพรวมและสถาปัตยกรรมระบบ

โครงงานนี้พัฒนาแพลตฟอร์มรับและประมวลผลข้อมูลจากอุปกรณ์ IoT แบบ Hybrid Cloud โดยเริ่มต้นออกแบบบนสถาปัตยกรรม *Kubernetes Microservices (Version 2)* บน Google Kubernetes Engine (GKE) ร่วมกับเครื่องสำรองภายในมหาวิทยาลัย (PSU Proxmox VE) ใช้ ThingsBoard CE 4.3.1.9 เป็นแกนกลางโดยไม่แก้ไขซอร์สโค้ด Java ของแกนระบบ แต่จัดการงานทั้งหมดผ่านชั้นรอบนอก ได้แก่ Terraform, Kubernetes Manifests (`k8s/`), Edge Simulator, Cloud Function Gen 2, สคริปต์อัตโนมัติ และ `Makefile`

== ตารางเครื่องและบริการหลักในระบบ

#figure(
  block(width: 100%)[
    #set text(size: 8.8pt)
    #table(
      columns: (1.2fr, 1.0fr, 1.2fr, 2.0fr),
      inset: (x: 5pt, y: 5pt),
      align: (left, center, left, left),
      table.header([*โหนด / บริการ*], [*สเปก / ประเภท*], [*IP / พอร์ต*], [*หน้าที่หลัก*]),
      [Client 1 (Laptop)], [macOS / Linux], [127.0.0.1:1884], [รัน Simulator + Mosquitto + Edge Bridge ยิงข้อมูลเซนเซอร์ชุดแรก],
      [sda-iot-client-vm], [GCE e2-small], [10.10.0.9 (IAP SSH)], [Client 2 บน Cloud ช่วยยิงโหลดคู่กับ Laptop (รวม 20 เซนเซอร์) เพื่อทดสอบ HPA],
      [Cloud Pub/Sub], [Serverless Queue], [topic: telemetry], [รับคิวข้อความ IoT กันข้อมูลสูญหายเมื่อทราฟฟิกพุ่งสูง (~220 msg/s)],
      [Cloud Function Gen 2], [Cloud Run (0--10)], [HTTPS POST], [ตรวจความถูกต้อง JSON 7 ค่า, ดึง Token จาก Secret Manager แล้วส่งต่อ],
      [External Hybrid LB], [Nginx TLS 1.3], [136.85.81.72 (:443 / :8883)], [ถือโดเมน `iot.jirakornsukmee.com` ส่งเข้า GKE หลัก + แบ่งโหลด/Failover ไป Proxmox],
      [sda-iot-gke], [GKE 1--3 Nodes], [136.85.46.179], [คลัสเตอร์หลักรัน ThingsBoard Microservices 17 Pods + 4 HPAs + CronJob Backup],
      [PSU Proxmox (Node 2)], [On-Premise VM], [:8080 / :1883], [เซิร์ฟเวอร์สำรองใน ม.อ. รัน Docker Compose รองรับ Hybrid Load Balancing และ Failover],
    )
  ],
  caption: [สรุปรายการเครื่องเซิร์ฟเวอร์และบริการหลักทั้งหมดในสถาปัตยกรรม Kubernetes V2],
)

== เส้นทางข้อมูลตั้งแต่ Edge ถึงฐานข้อมูล

1. Client 1 (Laptop) และ Client 2 (`sda-iot-client-vm`) รันตัวจำลองเซนเซอร์รวม 20 เครื่อง ส่งค่าเข้า Mosquitto (`127.0.0.1:1884`)
2. `scripts/edge_bridge.py` รวบข้อความเป็นชุด (Batch 25 ข้อความ/คำขอ) แล้วส่งขึ้น Google Cloud Pub/Sub
3. Pub/Sub ปลุก Cloud Function Gen 2 ให้ตรวจข้อมูล JSON 7 ค่า และส่ง `POST /api/v1/{token}/telemetry` ผ่าน HTTPS
4. External Hybrid LB ถอดรหัส TLS 1.3 บนโดเมน `https://iot.jirakornsukmee.com` แล้วส่งทราฟฟิกหลักเข้า GKE (80%) พร้อมรองรับการแบ่งโหลดและ Failover ไปยัง PSU Proxmox VE (20%)
5. ฝั่ง GKE ส่งต่อเข้า `tb-router` แยกตาม path ไปยัง Pod ของแต่ละ Microservice ผ่าน Apache Kafka 3.8.1 และบันทึกข้อมูลลง PostgreSQL 16

#figure(
  image("images/01_arch_v2.png", width: 100%),
  caption: [สถาปัตยกรรมระบบ Kubernetes V2 (Dual Edge Clients, Pub/Sub, Multi-Layer LB, GKE Microservices และ PSU Proxmox VE)],
)

== การแบ่งหน้าที่ Load Balancing และ Auto Scaling (3 ชั้น)

#figure(
  block(width: 100%)[
    #set text(size: 8.8pt)
    #table(
      columns: (1.1fr, 1.4fr, 2.5fr),
      inset: (x: 5pt, y: 5pt),
      align: (left, left, left),
      table.header([*กลไก*], [*ตำแหน่ง*], [*หน้าที่และเงื่อนไขการทำงาน*]),
      [LB ชั้น 1], [External Hybrid LB], [รับ HTTPS :443 / MQTTS :8883 บน `iot.jirakornsukmee.com` แบ่งโหลด 80% GKE / 20% Proxmox พร้อม Failover],
      [LB ชั้น 2], [tb-router-lb + tb-router], [Network LB (`136.85.124.55`) กระจายทราฟฟิกเข้า GKE และแยก path ไปยัง HTTP Transport, Core, Web UI, MQTT],
      [LB ชั้น 3], [Cloud Pub/Sub], [บัฟเฟอร์ข้อความจำนวนมากและกระจายเหตุการณ์เข้า Cloud Function Gen 2],
      [Scale ชั้น 1], [Cloud Run (Function Gen 2)], [ขยาย instance 0 -> 10 ตามโหลดจริง (~220 msg/s) และหดกลับเป็น 0 เมื่อว่าง],
      [Scale ชั้น 2], [Kubernetes HPA], [ตรวจค่า CPU ของ Pod เมื่อเกิน 60% ขยาย Pod อัตโนมัติ (`tb-http-transport` 2->6, `tb-mqtt-transport` 2->4)],
      [Scale ชั้น 3], [GKE Cluster Autoscaler], [เพิ่ม Worker Node 1 -> 3 เครื่อง (`e2-standard-2`) อัตโนมัติเมื่อ Pod เกินกำลังเครื่องที่มี],
    )
  ],
  caption: [สรุปบทบาท Load Balancing และ Auto Scaling ทั้ง 3 ชั้นในระบบ],
)

#figure(
  image("images/02b_scaling_failover.png", width: 100%),
  caption: [แผนผังการทำงานของ Auto-Scaling 3 ชั้น และกลไก Failover / Self-Healing เมื่อ Pod, ฐานข้อมูล หรือคลัสเตอร์ GKE ขัดข้อง],
)

// =============================================================================
// บทที่ 2
// =============================================================================
= การออกแบบและเทคโนโลยีที่ใช้

ทุกเครื่องมือและเวอร์ชันของ Python 3.13 กับ Terraform ถูกล็อกไว้ด้วย `pixi.toml` และ `pixi.lock` เพื่อให้สมาชิกทั้ง 3 คนรันคำสั่ง `Makefile` ได้ผลตรงกันทุกเครื่อง

== ฝั่ง Edge Simulator และ Batching Bridge

- ตัวจำลอง (`simulator/runner.py`) ใช้ Python Multithreading 1 เธรดต่อ 1 เซนเซอร์ (ทดสอบจริง 20 เซนเซอร์พร้อมกันจาก 2 Clients)
- ส่งข้อมูลเรียลไทม์ 7 ค่า: อุณหภูมิ (`temperature`), ความชื้น (`humidity`), `co2`, `pm25`, ความดัน (`pressure`), สัญญาณ (`rssi`), แบตเตอรี่ (`battery`)
- แนบ Server Attributes 4 ค่า: `location`, `zone`, `model`, `firmware`
- บรรจุตัวจำลองและ Bridge ลงคอนเทนเนอร์ใน `edge/Dockerfile` โดยใช้ non-root user (`edgeuser`)

=== ปัญหาที่พบกับ edge_bridge.py และวิธีแก้
- *ปัญหา:* เวอร์ชันแรกส่ง HTTP POST ไป Pub/Sub ทีละ 1 ข้อความแบบรอคำตอบ ทำให้ตันที่ราว 10--15 ข้อความ/วินาที ไม่พอสร้างโหลดทดสอบ HPA บน GKE
- *วิธีแก้:* เพิ่มคลาส `BatchPublisher` ใน `scripts/edge_bridge.py` รวบส่งทีละ 25 ข้อความ (หรือ flush ทุก 100 ms) ด้วย `ThreadPoolExecutor` 4 เธรด และรองรับการดึง Token จาก GCE Metadata Server อัตโนมัติสำหรับ Client 2 โดยไม่ต้องเก็บไฟล์คีย์

== Infrastructure as Code (Terraform แยก 2 โมดูล)

ทีมงานแยก Terraform ออกเป็น 2 state เพื่อลดความเสี่ยงเวลาสร้างหรือทำลายคลัสเตอร์ทดสอบ:
1. `terraform/` (Shared Network, Hybrid LB & Serverless): จัดการ VPC `sda-iot-vpc`, Subnet `10.10.0.0/24`, IAP SSH Firewall, External Hybrid LB VM (`sda-iot-vm`), Pub/Sub, Cloud Function Gen 2, Secret Manager และ Disk Snapshot
2. `terraform-v2/` (GKE Cluster, Client VM 2 & Observability): อ่าน VPC และ Pub/Sub ผ่าน `data` source เพื่อสร้าง Zonal GKE Cluster (`sda-iot-gke`, ฟรีค่า Control Plane), `sda-iot-client-vm`, Cloud Monitoring 12 กราฟ, 3 Alert Policies และ GCS Backup Bucket แบบแยกวงจรชีวิตอิสระ

== หน้าที่ของแต่ละบริการบน Google Cloud Platform

#figure(
  block(width: 100%)[
    #set text(size: 8.6pt)
    #table(
      columns: (1.35fr, 0.95fr, 2.7fr),
      inset: (x: 5pt, y: 4.5pt),
      align: (left, left, left),
      table.header([*Google Cloud Service*], [*หมวดงาน*], [*หน้าที่ในโครงงานนี้*]),
      [Google Kubernetes Engine (GKE)], [Container / K8s], [รันคลัสเตอร์หลัก `sda-iot-gke` แบบ Zonal (ฟรี Control Plane) จัดการ ThingsBoard Microservices 17 Pods, 4 HPAs และ Cluster Autoscaler (1--3 Nodes)],
      [Compute Engine (GCE)], [Compute / VM], [รัน `sda-iot-vm` (External Hybrid LB TLS 1.3), `sda-iot-client-vm` (Client 2 ช่วยยิงโหลด IoT) และตั้ง Disk Snapshot รายวัน],
      [Cloud Load Balancing], [Networking / LB], [สร้าง Network LB (`tb-router-lb`, IP `136.85.46.179`) กระจายทราฟฟิกเข้า `tb-router` บน GKE พร้อมตรวจสุขภาพ Pod],
      [Cloud Pub/Sub], [Messaging], [เป็นคิวกลาง (`topic: telemetry`) รับข้อความจาก Edge Bridge ทั้ง 2 เครื่อง กันข้อมูลหล่นเวลาทราฟฟิกพุ่งแล้วส่งต่อให้ Cloud Function],
      [Cloud Functions Gen 2 / Cloud Run], [Serverless], [รันฟังก์ชัน Python ตรวจความถูกต้องของ JSON 7 ค่า แล้วส่งเข้า ThingsBoard ขยายตัวอัตโนมัติ 0--10 instances และหดเป็น 0 เมื่อว่าง],
      [Cloud Build & Artifact Registry], [Build / Image], [สร้างและเก็บคอนเทนเนอร์อิมเมจของ Cloud Function Gen 2 อัตโนมัติตอนรัน Terraform],
      [Secret Manager], [Security], [เก็บรหัสผ่าน PostgreSQL (`sda-iot-pg-password`) และโทเคนอุปกรณ์ (`sda-iot-device-tokens`) แบบเข้ารหัส ไม่วางรหัสใน Git],
      [Cloud Storage (GCS)], [Storage / Backup], [เก็บไฟล์สำรองฐานข้อมูล `.sql.gz` จากทั้ง `make k8s-backup` และ CronJob รายวัน (`02:00` น.) บน Private Bucket (ลบอัตโนมัติหลัง 7 วัน)],
      [VPC & Cloud Firewall], [Networking], [สร้างเครือข่ายส่วนตัว `sda-iot-vpc` (`10.10.0.0/24`) ตั้งกฎ Fail-Closed เปิดเฉพาะพอร์ตที่จำเป็น (`:443`, `:8883`) และปิด `:22` สาธารณะ],
      [IAP & Cloud IAM], [Access Control], [บังคับ SSH ผ่าน IAP (`35.235.240.0/20`) เท่านั้น และแยกสิทธิ์ Service Account 5 ตัวตามหลัก Least Privilege],
      [Cloud Monitoring & Logging], [Observability], [แสดง Dashboard กราฟสด 12 แผงพร้อมคำอธิบายภาษาไทย, ตรวจ Uptime (`/healthz`), ส่งแจ้งเตือน 3 เงื่อนไขผ่าน Email และรวม Log ทุกบริการ],
      [Cloud Billing & Budgets], [FinOps], [คุมงบประมาณ 600 บาท พร้อมแจ้งเตือนที่ 50%, 90% และ 100% เพื่อคุมค่าใช้จ่ายจริง],
    )
  ],
  caption: [สรุปหน้าที่ของบริการ Google Cloud Platform ทั้ง 12 รายการที่ใช้ในโครงงาน],
)

== สถาปัตยกรรม Kubernetes Microservices บน GKE

แยก ThingsBoard CE 4.3.1.9 ออกเป็น 8 ไฟล์ใน `k8s/` (รวม `07-pg-backup-cronjob.yaml` สำหรับสำรองฐานข้อมูลอัตโนมัติรายวัน) เพื่อให้แต่ละบริการขยายตัวอิสระโดยแคชไม่ตีกัน:
- *ฐานข้อมูลและระบบคิวภายใน:* PostgreSQL 16 (PVC 10 GiB), Redis 7, ZooKeeper 3.9, Apache Kafka 3.8.1 (KRaft)
- *Microservices ย่อย:* `tb-node` (Core + Rule Engine), `tb-http-transport` (:8081), `tb-mqtt-transport` (:1883), `tb-web-ui` (:8090), `tb-js-executor`
- *ตัวแยกเส้นทาง (`tb-router`):* `/api/v1/*` -> HTTP Transport, `/api/*` และ WS -> `tb-node`, `/` -> Web UI, TCP `:1883` -> MQTT Transport

#figure(
  image("images/02_live_gke.png", width: 100%),
  caption: [แผนผังระบบ Kubernetes V2 จริงบน GKE Worker Node 3 เครื่อง (17 Pods, 4 HPAs, Hybrid LB และ Dual Edge Clients)],
)

== เครื่องสำรองบน PSU Proxmox VE และ Hybrid Load Balancer

- สร้าง VM `Node 2` บน PSU Proxmox VE รัน ThingsBoard CE 4.3.1.9 + PostgreSQL 16 ด้วย Docker Compose ชุดเดียวกับฝั่งพัฒนา
- ตั้งค่า Hybrid LB ใน `proxy/nginx-hybrid-lb.conf.template` แบ่งน้ำหนัก Primary GKE (`weight=4`, 80%) และ Secondary Proxmox (`weight=1`, 20%)
- เปิด `max_fails=3 fail_timeout=15s` และ `proxy_next_upstream error timeout http_502 http_503 http_504` เพื่อให้สลับไป Proxmox อัตโนมัติเมื่อฝั่งหลักขัดข้อง

#figure(
  kind: image,
  img_placeholder(
    "images/placeholder_proxmox_vm.png",
    "หน้าจอ PSU Proxmox VE Web UI แสดงเครื่อง VM Node 2 และผล docker ps (thingsboard + postgres)",
  ),
  caption: [เครื่องเซิร์ฟเวอร์สำรอง Node 2 บน PSU Proxmox VE],
)

// =============================================================================
// บทที่ 3
// =============================================================================
= ขั้นตอนการติดตั้งและพัฒนา (Kubernetes V2)

== 1. เตรียมสภาพแวดล้อมและทดสอบระบบฐานบนเครื่องพัฒนา

1. ติดตั้ง environment ที่ล็อกเวอร์ชันไว้ด้วย Pixi และทดสอบ Unit Tests:
```bash
make setup
make up
make test-unit
```
2. ทดสอบ Edge Broker (`127.0.0.1:1884`) และ Bridge ด้วย `make edge-up` และ `make edge-bridge`

=== ปัญหาที่พบ (macOS Docker)
Docker Desktop บน macOS ไม่อนุญาตให้ bind-mount ไฟล์ `edge/mosquitto.conf` จากใต้โฟลเดอร์ `Desktop` ทีมงานจึงเพิ่ม fallback ใน `Makefile` (`edge-up`) ส่ง config ผ่าน environment variable เข้าคอนเทนเนอร์ `eclipse-mosquitto:2` แทนเมื่อ mount ไม่ผ่าน

== 2. สร้างโครงสร้างพื้นฐาน Cloud, GKE Cluster และ Serverless Pipeline

รัน Terraform ทั้ง 2 โมดูลเพื่อสร้าง VPC, Pub/Sub, Cloud Function Gen 2, Secret Manager, External Hybrid LB VM, คลัสเตอร์ GKE (`sda-iot-gke`), Client VM 2 และ Cloud Monitoring Dashboard 12 กราฟ:

```bash
# 1. สร้าง Shared VPC, Pub/Sub, Cloud Function, Secret Manager และ Hybrid LB VM
make deploy

# 2. สร้าง GKE Cluster, Client VM 2, Cloud Monitoring และ GCS Backup Bucket
make v2-tf-init && make v2-tf-validate && make v2-apply
```

#figure(
  image("images/03_pubsub.png", width: 90%),
  caption: [Topic `telemetry` และ Subscription บน Google Cloud Pub/Sub],
)

== 3. ติดตั้ง ThingsBoard Microservices บน GKE และซิงก์อุปกรณ์ 20 เซนเซอร์

```bash
# เชื่อม kubectl เข้าคลัสเตอร์ GKE และ deploy 17 Pods + 4 HPAs + Network LB
gcloud container clusters get-credentials sda-iot-gke \
  --zone=asia-southeast1-b --project=sda-iot-240-229-042-098-135
GCP_PROJECT_ID=sda-iot-240-229-042-098-135 make k8s-deploy

# ซิงก์ Device Token 20 เซนเซอร์เข้า Secret Manager และผูกท่อ Pub/Sub เข้า GKE
make v2-demo-pubsub
```

=== ปัญหาที่พบตอนติดตั้ง GKE จริงและวิธีแก้
1. *Debian 12 ไม่มีแพ็กเกจ `docker-compose-v2`:* แก้ startup script ของ Client VM 2 ใน `terraform-v2/main.tf` เป็น `docker.io` และ `make`
2. *`tb-web-ui` ฟังพอร์ต 8090 ไม่ใช่ 8080:* แก้ `targetPort` และ probe ใน `k8s/04-tb-microservices.yaml` เป็น `8090`
3. *Transport pods ขาด `/config/logback.xml`:* เพิ่ม `ConfigMap` (`tb-transport-config`) mount เข้า `/config` ของทั้ง `tb-http-transport` และ `tb-mqtt-transport`
4. *ความปลอดภัยของรหัสฐานข้อมูล:* ใน `scripts/k8s_deploy.sh` เลี่ยงการส่งรหัสผ่าน `--from-literal` (กันหลุดใน `ps`) โดยเขียนลงไฟล์ชั่วคราวสิทธิ์ `0600` ส่งผ่าน `--from-file` แล้วลบออกทันทีด้วย `trap`

== 4. ตั้งค่า External TLS 1.3 Hybrid LB, RBAC และกฎแจ้งเตือน

1. เปิดโหมด External Hybrid LB บน `sda-iot-vm` ด้วย `make v2-lb-enable` (`scripts/configure_hybrid_lb.sh`) เพื่อถอดรหัส HTTPS TLS 1.3 บนโดเมน `https://iot.jirakornsukmee.com` แล้วส่งทราฟฟิกเข้า GKE (`136.85.124.55:80`) พร้อมรองรับโหนดสำรอง PSU Proxmox VE
2. สร้างบัญชีแยกสิทธิ์ด้วย `make setup-customers` ให้ `user1@sda.local` เห็นเฉพาะ `iot-sensor-01`
3. สร้างกฎแจ้งเตือนอุณหภูมิ > 35 C ด้วย `make setup-alarm` และระบบสำรองข้อมูลด้วย `make k8s-backup` และ `make gvm-snapshot`

=== ปัญหาที่พบ (RBAC และ Dashboard) และวิธีแก้
- เดิมชื่อ Customer `Customer A` ชนกับข้อมูลเดโม และฟังก์ชัน `build_dashboard_payload()` ล้าง `assignedCustomers` ทิ้งทุกครั้งที่รัน simulator จน User 1 ติด `HTTP 403`
- แก้เป็นชื่อ `SDA Customer 1` และปรับ `simulator/thingsboard.py` ให้คง `assignedCustomers` เดิมไว้ทุกครั้ง พร้อมเขียน unit test ตรวจซ้ำ

// =============================================================================
// บทที่ 4
// =============================================================================
= ผลการทดสอบระบบ

== ผล Unit Tests และ Validation

- `make test-unit` ผ่านครบทั้ง 8 suite (65 เคส, 0 fail): `test_simulator`, `test_configure_access`, `test_functions`, `test_edge_bridge`, `test_security`, `test_recovery`, `test_customers`, `test_phase5_v2`
- `make tf-validate` และ `make v2-tf-validate` ผ่านทั้งคู่ (`Success! The configuration is valid.`)
- ตรวจสอบไฟล์ YAML ใน `k8s/` ครบทั้ง 8 ไฟล์ (รวม `CronJob` สำรองฐานข้อมูลรายวัน) และ `bash -n` สคริปต์ทั้งหมดผ่าน 100%

== ผล Serverless Autoscaling (Cloud Run)

ทดสอบยิงโหลดพร้อมกันจาก 2 Edge Clients (`Laptop` + `sda-iot-client-vm`, รวม 20 เซนเซอร์ พุ่งสูงสุด ~220 ข้อความ/วินาที) ผ่าน `Edge Bridge -> Pub/Sub -> Cloud Function Gen 2` พบว่า Cloud Run ขยายจาก `0 -> 10` instances อัตโนมัติเพื่อระบายคิวอย่างรวดเร็ว และหดกลับเป็น `0` เมื่อหยุดส่ง

#figure(
  image("images/04_cloud_run_autoscale.png", width: 94%),
  caption: [Cloud Run ขยายตัวจาก 0 เป็น 10 instances อัตโนมัติระหว่างยิงโหลด 2 Clients เข้า GKE],
)

== ผล GKE Microservices, HPA, Cluster Autoscaler และ Self-Healing

1. *Deploy และ Node Auto-Scaling บน GKE:* Pod ขึ้น `1/1 Running` ครบ 17 ตัว, Cluster Autoscaler ขยาย Worker Node จนครบ `3` เครื่อง (รวมทั้งโปรเจกต์ 5 VMs รันพร้อมกันบน GCP) และเข้าถึงผ่านโดเมน `https://iot.jirakornsukmee.com` (`HTTP/2 200`, `x-upstream-addr: 136.85.124.55:80`)
2. *Dual-Client Load Test:* ยิงโหลด 20 เซนเซอร์จากทั้ง Laptop และ `sda-iot-client-vm` พร้อมกัน (อัตราข้อความเข้า Pub/Sub สูงสุด ~220 msg/s และยิงเข้า GKE ~175 HTTP req/s) ดัน `tb-http-transport-hpa` ขยายจาก `2 -> 6` Pods (`141%/60%`) และ `tb-mqtt-transport-hpa` ขยายเต็ม `2 -> 4` Pods (`160%/60%`)
3. *Pod Self-Healing:* สั่งลบ `tb-http-transport-58959df9bc-qb4fj` กลางการยิงโหลด หน้าเว็บผ่าน LoadBalancer ยังตอบ `HTTP/1.1 200 OK` ตลอดเวลา และ Kubernetes สร้าง Pod ตัวใหม่ (`...-55s56`) ขึ้นมา `1/1 Running` แทนอัตโนมัติ

#figure(
  image("images/17_gke_5_vms.png", width: 94%),
  caption: [เครื่อง VM ทั้ง 5 ตัวบน Google Compute Engine (3 Auto-Scaled GKE Worker Nodes, Client VM 2 และ Hybrid LB VM)],
)

#figure(
  image("images/05_cloud_monitoring_gke.jpg", width: 96%),
  caption: [Cloud Monitoring Dashboard 12 กราฟ แสดงทราฟฟิก ~220 msg/s, 175 req/s, Cloud Run 0->10, K8s HPA Pod Count, เส้นทริกเกอร์ 60% และ 3 GKE Nodes],
)

=== วิธีอ่านกราฟ Cloud Monitoring Dashboard (12 กราฟ)
#figure(
  block(width: 100%)[
    #set text(size: 8.4pt)
    #table(
      columns: (0.75fr, 1.55fr, 2.7fr),
      inset: (x: 5pt, y: 4pt),
      align: (center, left, left),
      table.header([*กราฟที่*], [*ชื่อกราฟ*], [*วิธีอ่านค่าและจุดสังเกตสำคัญ*]),
      [1--2], [IoT Traffic In & Server Throughput], [เส้นฟ้าในกราฟ 1 คือจำนวนข้อความเข้า Pub/Sub (พุ่ง ~220 msg/s) ส่วนพื้นที่ฟ้าในกราฟ 2 คือ HTTP 2xx ที่ยิงเข้า GKE จริง (~175 req/s)],
      [3], [Scale Layer 1 — Cloud Run (0->10)], [แท่งสีฟ้าคือจำนวน Cloud Run instance ที่กำลังประมวลผล (ขยาย 0->10 เต็มเพดาน) และแท่งเขียวคือ Warm Standby ที่รอรับโหลดต่อ],
      [4--5], [Scale Layer 2 — HPA & 60% Trigger], [กราฟ 5 มีเส้นประแดงที่ 0.6 (CPU 60%): เมื่อเส้น CPU ของ `tb-http-transport` ทะลุเส้นแดง กราฟ 4 จะเด้งเพิ่มจำนวน Pod อัตโนมัติทันที],
      [6], [Scale Layer 3 — GKE Worker Nodes], [แสดงเส้น CPU % ของ Worker Node ทั้ง 3 เครื่อง (`e2-standard-2`) ที่ Cluster Autoscaler ขยายมารับโหลดร่วมกัน],
      [7--8], [Server Latency & Queue Backlog], [กราฟ 7 แสดงความเร็วตอบกลับ p50/p95 (ms) ส่วนกราฟ 8 ดูคิว Pub/Sub ค้าง (เส้น Eventarc ลดกลับ 0 ทันทีเมื่อระบายคิวเสร็จ)],
      [9--11], [Individual Pod CPU / Network / RAM], [แยกแสดงชื่อ Pod รายตัว (`kafka-0`, `postgres-0`, `tb-http-transport-...`) ช่วยติดตามการสลับชื่อ Pod ตอน Self-Healing],
      [12], [Edge Client VM #2 CPU %], [แสดงการใช้งาน CPU ของ `sda-iot-client-vm` ขณะยิงโหลดคู่กับ Laptop เพื่อยืนยันว่าสร้างทราฟฟิกจาก 2 แหล่งพร้อมกันจริง],
    )
  ],
  caption: [คู่มือวิธีอ่านกราฟทั้ง 12 แผงบน Google Cloud Monitoring Dashboard],
)

#photo_grid(cols: 2, (
  figure(image("images/15_k8s_hpa_watch.png", width: 100%), caption: [ผล `kubectl get hpa -w` ขยาย `tb-http-transport` เต็ม 6/6 และ `tb-mqtt-transport` เต็ม 4/4 Pods]),
  figure(image("images/15_k8s_hpa_selfheal.png", width: 100%), caption: [ผลลบ Pod กลางโหลดยังตอบ `HTTP/1.1 200 OK` และสร้าง Pod ชื่อใหม่แทนอัตโนมัติ]),
))

== ผล Hybrid Load Balancing และ Failover (`https://iot.jirakornsukmee.com` -> GKE)

1. ตั้งค่า Nginx บน `sda-iot-vm` ด้วย `make v2-lb-enable` (`scripts/configure_hybrid_lb.sh`) ถอดรหัส HTTPS TLS 1.3 บนโดเมน `https://iot.jirakornsukmee.com` แล้วส่งทราฟฟิกไปยัง GKE (`136.85.124.55:80`) โดยมีโหนดสำรองเตรียมรับ Failover อัตโนมัติ (และรองรับพารามิเตอร์ `PROXMOX_HOST` เพื่อแบ่งโหลด 80% GKE / 20% PSU Proxmox VE ทันที)
2. ตรวจสอบ Header ตอบกลับด้วย `curl -sSI https://iot.jirakornsukmee.com/` ได้รับ `HTTP/2 200`, HSTS, CSP และ `x-upstream-addr: 136.85.124.55:80` ยืนยันว่าคำขอผ่าน External Hybrid LB เข้าสู่คลัสเตอร์ GKE จริง

#figure(
  image("images/20_hybrid_lb_headers.png", width: 92%),
  caption: [ผลตรวจสอบ Header ของ External TLS 1.3 Hybrid LB บน `https://iot.jirakornsukmee.com` ส่งต่อไปยัง GKE (`136.85.124.55:80`)],
)

== ผลแยกสิทธิ์ผู้ใช้ (Multi-User RBAC — Admin 20 เซนเซอร์ vs User 1)

- Admin (`tenant@thingsboard.org`): เห็นเซนเซอร์ครบทั้ง 20 เครื่อง (`1 - 10 of 20`) พร้อม Attributes 4 ค่า, กราฟ 7 ค่าเรียลไทม์, Alarm และเมนูจัดการระบบ
- Customer (`user1@sda.local`): เห็นเฉพาะ `iot-sensor-01` และถูกปฏิเสธด้วย `HTTP 403` เมื่อยิงเข้าอุปกรณ์อื่นหรือ `POST /api/device`

#photo_grid(cols: 2, (
  figure(image("images/06_admin_dashboard.png", width: 100%), caption: [หน้า Dashboard ฝั่ง Admin บน GKE เห็นเซนเซอร์ครบทั้ง 20 เครื่อง (`1 - 10 of 20`)]),
  figure(image("images/07_user1_dashboard.png", width: 100%), caption: [หน้า Dashboard ฝั่ง User 1 เห็นเฉพาะ `iot-sensor-01` (แยกสิทธิ์เด็ดขาด)]),
))

== ผลระบบแจ้งเตือน (ThingsBoard Alarm และ Google Cloud Alerts)

ระบบมีการแจ้งเตือน 3 ระดับ ครอบคลุมทั้งฝั่งอุปกรณ์ IoT, โครงสร้างพื้นฐานบน Cloud และงบประมาณ:

1. *ฝั่งอุปกรณ์ IoT (ThingsBoard):* รัน `make setup-alarm` ส่งค่า 40.0 C -> เกิด CRITICAL Alarm ทันทีบนหน้าเว็บ และเมื่อส่งค่า <= 35.0 C สถานะเคลียร์กลับเป็นปกติอัตโนมัติ
2. *ฝั่งโครงสร้างพื้นฐาน (Google Cloud Monitoring + Email):* สร้างผ่าน `terraform-v2/monitoring.tf` รวม 3 กฎ ได้แก่ แจ้งเตือนเมื่อ Uptime Check (`/healthz`) ของ GKE LB ล่มเกิน 2 นาที, เมื่อ GKE Worker Node CPU > 70% นาน 2 นาที และเมื่อคิว Pub/Sub ค้างเกิน 500 ข้อความนาน 2 นาที พร้อมผูก Notification Channel แจ้งเตือนตรงไปยัง Email และใส่คำอธิบายภาษาไทยครบทั้ง 12 กราฟ
3. *ฝั่งงบประมาณ (Cloud Billing Budget):* แจ้งเตือนอัตโนมัติเมื่อค่าใช้จ่ายแตะ 50%, 90% และ 100% ของงบ 600 บาท

#photo_grid(cols: 2, (
  figure(image("images/09_alarm_critical.png", width: 100%), caption: [CRITICAL Alarm เมื่ออุณหภูมิ 40.0 C]),
  figure(image("images/10_alarm_cleared.png", width: 100%), caption: [สถานะ Cleared เมื่ออุณหภูมิกลับสู่ปกติ]),
))

#figure(
  image("images/16_cloud_monitoring_alerts.png", width: 94%),
  caption: [หน้า Google Cloud Monitoring Alerting แสดงกฎแจ้งเตือน 3 ข้อที่สร้างด้วย Terraform และการทริกเกอร์จริงเมื่อโหลดพุ่ง],
)

// =============================================================================
// บทที่ 5
// =============================================================================
= ความปลอดภัย การสำรองข้อมูล และ FinOps

== ความปลอดภัยและ IAM

- *เครือข่ายและ SSH:* ปิดพอร์ต 22 สาธารณะ บังคับเข้าผ่าน Google IAP (`35.235.240.0/20`) + OS Login + Shielded VM ทุกเครื่อง
- *การเข้ารหัส:* HTTPS (:443) และ MQTTS (:8883) ด้วย TLS 1.3 (Let's Encrypt, `Verify return code: 0`) พร้อม HSTS, CSP และ Rate Limit แยกเฉพาะหน้า Login/2FA (`10 req/min`)
- *Least-Privilege IAM & Secrets:* ไม่เก็บรหัสผ่านใน Git ใช้ Secret Manager และแยก Service Account 5 ตัวตามหน้าที่ (เช่น `sda-iot-client-vm` มีสิทธิ์เฉพาะ `pubsub.publisher`)

#photo_grid(cols: 2, (
  figure(image("images/08_https_tls.png", width: 100%), caption: [ใบรับรอง HTTPS TLS 1.3 บนโดเมนจริง]),
  figure(image("images/14_secret_manager.png", width: 100%), caption: [การจัดเก็บรหัสผ่านและ Token บน Secret Manager]),
))

#figure(
  image("images/13_iam_roles.png", width: 84%),
  caption: [สิทธิ์บัญชีสมาชิกและ Service Account บน IAM (ปิดบังอีเมลส่วนตัว)],
)

== การสำรองและกู้คืนข้อมูล (3 ระดับ)

1. *ระดับ Container / Pod:* Kubernetes Pod Self-Healing (ทดสอบลบ `tb-http-transport` กลางโหลดแล้วสร้างใหม่ทันที) และ Docker `restart: unless-stopped`
2. *ระดับฐานข้อมูล (Manual + Scheduled CronJob):* สั่งสำรองเฉพาะกิจด้วย `make k8s-backup` และตั้งเวลารายวันอัตโนมัติด้วย Kubernetes `CronJob` (`pg-backup-daily` รันทุกวัน 02:00 น. ICT ใน `k8s/07-pg-backup-cronjob.yaml`) ทำ `pg_dump | gzip` ตรวจ `gzip -t` แล้วอัปโหลดขึ้น GCS Private Bucket (เก็บ 7 วัน) ผ่าน GKE Workload Identity พร้อมรองรับการซิงก์ไฟล์ `.sql.gz` เดียวกันลงโหนดสำรองเพื่อให้ 20 เซนเซอร์และ Access Token ตรงกันตอน Failover
3. *ระดับดิสก์และเซิร์ฟเวอร์ (Scheduled Snapshots):* ตั้งเวลา GCE Disk Snapshot รายวัน (`04:00` UTC, เก็บย้อนหลัง 3 วัน) ทั้ง `sda-iot-daily-snapshot` (`sda-iot-vm`) และ `sda-iot-v2-daily-snapshot` (`sda-iot-client-vm`) คู่กับสแนปช็อตเฉพาะกิจ 3.49 GB (`make gvm-snapshot`) และเครื่องสำรองบน PSU Proxmox VE

#photo_grid(cols: 2, (
  figure(image("images/21_gcs_k8s_backup.png", width: 100%), caption: [สำรองฐานข้อมูล GKE PostgreSQL (`.sql.gz`, 23.41 MiB) ขึ้น GCS Private Bucket]),
  figure(image("images/11_snapshot.png", width: 100%), caption: [GCE Disk Snapshot ขนาด 3.49 GB สำหรับกู้คืนเครื่อง VM]),
))

== การคุมต้นทุน (FinOps)

- ตั้ง Budget Alert 600 บาท (เตือนที่ 50%, 90%, 100%) ใช้จริงเพียง `15.30` บาท (2.5% ของงบ)
- เลือก Zonal GKE (`sda-iot-gke` ฟรีค่า Control Plane `฿0.00/เดือน`), Cloud Run Scale-to-Zero (`min=0`) และสั่งปิด VM ด้วย `make gvm-down`
- หลังจบการทดสอบสั่ง `make k8s-destroy` และ `make v2-destroy` ลบครบ 24 resources ตรวจซ้ำบน GCP แล้วไม่พบ VM, GKE, LB หรือ Disk ค้างกินเครดิต

#photo_grid(cols: 2, (
  figure(image("images/18_gke_cluster_free.png", width: 100%), caption: [คลัสเตอร์ Zonal GKE `sda-iot-gke` (Control Plane ฟรี `฿0.00/เดือน`, 100% healthy)]),
  figure(image("images/12_finops_budget.png", width: 100%), caption: [สรุปค่าใช้จ่ายจริงบน GCP Billing (15.30 บาท จากงบ 600.00 บาท)]),
))

// =============================================================================
// บทที่ 6
// =============================================================================
= สรุปผลและตารางเกณฑ์ประเมิน (Rubric)

ระบบทำงานได้ครบทุกส่วนตามโครงสร้าง Hybrid Cloud IoT บน Kubernetes V2 ตั้งแต่ตัวจำลอง 2 เครื่อง (20 เซนเซอร์), Pub/Sub + Cloud Function Gen 2, GKE Microservices (17 Pods / 3 Nodes / 4 HPAs), Hybrid Failover ร่วมกับ PSU Proxmox VE, แยกสิทธิ์ Admin (20 เซนเซอร์) / User 1 (`HTTP 403`), แจ้งเตือนทั้งฝั่ง ThingsBoard และ Cloud Monitoring ไปจนถึง Backup/Snapshot และ FinOps

#figure(
  block(width: 100%)[
    #set text(size: 8.8pt)
    #table(
      columns: (1.0fr, 3.6fr, 0.5fr),
      inset: (x: 5pt, y: 5pt),
      align: (left, left, center),
      table.header([*หมวด*], [*รายการและหลักฐานที่ดำเนินการ*], [*สถานะ*]),
      [Category I (3%)], [Docker, Cloud Function, Cloud Build/Cloud Run, GKE + GCE VMs (`sda-iot-vm` Hybrid LB + Client VM 2), Proxmox (Node 2)], [ครบ],
      [Category II (3%)], [Terraform (2 โมดูล), Dockerfile (`edge/Dockerfile`), YAML (Compose + 8 ไฟล์ `k8s/` รวม CronJob), Git, Makefile], [ครบ],
      [Category III (3%)], [Pub/Sub (`BatchPublisher`), K8s (GKE 17 Pods / 3 Nodes), Autoscaling (Cloud Run + HPA + Cluster), LB (Network LB + Hybrid LB)], [ครบ],
      [Category IV (3%)], [Snapshot Schedule (3 วัน, 3.49 GB), Scheduled DB Backup (K8s CronJob + GCS 7 วัน), Monitoring (12 กราฟไทย), Alert (Alarm >35 C + 3 Cloud Alerts ทาง Email + Budget), IAM (5 SAs + Workload Identity), Security (TLS 1.3 + IAP)], [ครบ],
      [Category V (3%)], [Hybrid Clouds (GCP GKE + Proxmox), Multiusers (IAM + Admin 20 เครื่อง / User 1 403), IoTs, Multithreading, Parallel Programming, Concurrency, FinOps (15.30 / 600 บาท)], [ครบ],
      [Category VI (3%)], [Secret Manager, Pixi Locked Env, IAP-Only SSH, Locust Load Test และ 8 Unit Test Suites (65 เคส)], [ครบ],
    )
  ],
  caption: [สรุปความครอบคลุมตามเกณฑ์รายวิชา 240-229 (Sec 02, กลุ่ม 7: Docky)],
)
