#import "report_template.typ": *

#show: assignment_report.with(
  assignment_no: none,
  title:         "รายงานโครงงานย่อย: แพลตฟอร์ม IoT แบบ Hybrid Cloud",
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

โครงงานนี้สร้างแพลตฟอร์มรับข้อมูลจากอุปกรณ์ IoT แบบ Hybrid Cloud โดยใช้ ThingsBoard CE 4.3.1.9 เป็นแกนกลาง ทีมงานไม่แก้ไขซอร์สโค้ด Java ของ ThingsBoard แต่วางงานทั้งหมดไว้ที่ชั้นรอบนอก (Terraform, Kubernetes, Simulator, Cloud Function, สคริปต์ และ Makefile)

== ตารางเครื่องและบริการหลักในระบบ

#figure(
  block(width: 100%)[
    #set text(size: 8.8pt)
    #table(
      columns: (1.2fr, 1.0fr, 1.2fr, 2.0fr),
      inset: (x: 5pt, y: 5pt),
      align: (left, center, left, left),
      table.header([*โหนด / บริการ*], [*สเปก / ประเภท*], [*IP / พอร์ต*], [*หน้าที่หลัก*]),
      [Client 1 (Laptop)], [macOS / Linux], [127.0.0.1:1884], [รัน Simulator + Mosquitto + Edge Bridge ยิงข้อมูลชุดแรก],
      [sda-iot-client-vm], [GCE e2-small], [10.10.0.3 (IAP SSH)], [Client 2 บน Cloud ช่วยยิงโหลดคู่กับ Laptop เพื่อดัน HPA],
      [Cloud Pub/Sub], [Serverless Queue], [topic: telemetry], [รับคิวข้อความ IoT กันข้อมูลหายเวลาทราฟฟิกพุ่ง],
      [Cloud Function Gen 2], [Cloud Run (0--10)], [HTTPS POST], [ตรวจ JSON 7 ค่า, ดึง Token จาก Secret Manager แล้วส่งต่อ],
      [External Hybrid LB], [Nginx TLS 1.3], [136.85.81.72 (:443 / :8883)], [ถือโดเมน iot.jirakornsukmee.com แบ่งโหลด 80% GKE / 20% Proxmox + Failover],
      [sda-iot-gke], [GKE 2--3 Nodes], [136.85.124.55], [คลัสเตอร์หลักรัน ThingsBoard Microservices 17 Pods + 4 HPAs],
      [PSU Proxmox (Node 2)], [On-Premise VM], [:8080 / :1883], [เซิร์ฟเวอร์สำรองใน ม.อ. รัน Docker Compose รับ Failover],
    )
  ],
  caption: [สรุปรายการเครื่องเซิร์ฟเวอร์และบริการหลักทั้งหมดในระบบ],
)

== เส้นทางข้อมูลตั้งแต่ Edge ถึงฐานข้อมูล

1. Client 1 (Laptop) และ Client 2 (`sda-iot-client-vm`) รันตัวจำลองเซนเซอร์ส่งค่าเข้า Mosquitto (`127.0.0.1:1884`)
2. `scripts/edge_bridge.py` รวบข้อความเป็นชุด (Batch) แล้วส่งขึ้น Google Cloud Pub/Sub
3. Pub/Sub ปลุก Cloud Function Gen 2 ให้ตรวจข้อมูลและส่ง `POST /api/v1/{token}/telemetry` ผ่าน HTTPS
4. External Hybrid LB ถอดรหัส TLS 1.3 แล้วกระจายโหลด 80% ไปยัง GKE Cluster และ 20% ไปยัง PSU Proxmox VE
5. ฝั่ง GKE ส่งต่อเข้า `tb-router` แยกตาม path ไปยัง Pod ของ Microservice และเก็บลง PostgreSQL 16

#figure(
  image("images/01_arch_v2.png", width: 100%),
  caption: [สถาปัตยกรรมระบบ V2 (Dual Edge Clients, Pub/Sub, Multi-Layer LB, GKE HPA และ PSU Proxmox VE)],
)

== การแบ่งหน้าที่ Load Balancing และ Auto Scaling

#figure(
  block(width: 100%)[
    #set text(size: 8.8pt)
    #table(
      columns: (1.1fr, 1.4fr, 2.5fr),
      inset: (x: 5pt, y: 5pt),
      align: (left, left, left),
      table.header([*กลไก*], [*ตำแหน่ง*], [*หน้าที่และเงื่อนไขการทำงาน*]),
      [LB ชั้น 1], [External Hybrid LB], [รับ HTTPS :443 / MQTTS :8883, แบ่งโหลด 80% GKE / 20% Proxmox พร้อม Failover],
      [LB ชั้น 2], [tb-router-lb + tb-router], [กระจายทราฟฟิกเข้า GKE และแยก path ไปยัง HTTP Transport, Core, Web UI, MQTT],
      [LB ชั้น 3], [Cloud Pub/Sub], [บัฟเฟอร์ข้อความจำนวนมากและกระจายเหตุการณ์เข้า Cloud Function],
      [Scale ชั้น 1], [Cloud Run (Function Gen 2)], [ขยาย instance 0 -> 10 ตามโหลดจริง (~220 msg/s) และหดกลับเป็น 0 เมื่อว่าง],
      [Scale ชั้น 2], [Kubernetes HPA], [ดูค่า CPU ของ Pod เมื่อเกิน 60% ขยาย Pod อัตโนมัติ (HTTP 2->6, MQTT 2->4)],
      [Scale ชั้น 3], [GKE Cluster Autoscaler], [เพิ่ม Worker Node 1 -> 3 เครื่อง (e2-standard-2) เมื่อ Pod เกินกำลังเครื่องที่มี],
    )
  ],
  caption: [สรุปบทบาท Load Balancing และ Auto Scaling ทั้ง 3 ชั้น],
)

// =============================================================================
// บทที่ 2
// =============================================================================
= การออกแบบและเทคโนโลยีที่ใช้

ทุกเครื่องมือและเวอร์ชันของ Python 3.13 กับ Terraform ถูกล็อกไว้ด้วย `pixi.toml` และ `pixi.lock` เพื่อให้สมาชิกทั้ง 3 คนรันคำสั่ง `Makefile` ได้ผลตรงกันทุก OS

== ฝั่ง Edge Simulator และ Batching Bridge

- ตัวจำลอง (`simulator/runner.py`) ใช้ Python Multithreading 1 เธรดต่อ 1 เซนเซอร์
- ส่งข้อมูลเรียลไทม์ 7 ค่า: อุณหภูมิ (`temperature`), ความชื้น (`humidity`), `co2`, `pm25`, ความดัน (`pressure`), สัญญาณ (`rssi`), แบตเตอรี่ (`battery`)
- แนบ Server Attributes 4 ค่า: `location`, `zone`, `model`, `firmware`
- บรรจุตัวจำลองและ Bridge ลงคอนเทนเนอร์ใน `edge/Dockerfile` โดยใช้ non-root user (`edgeuser`)

=== ปัญหาที่พบกับ edge_bridge.py เดิม
เวอร์ชันแรกส่ง HTTP POST ไป Pub/Sub ทีละ 1 ข้อความแบบรอคำตอบ ทำให้ตันที่ราว 10--15 ข้อความ/วินาที ไม่พอไปดัน HPA บน GKE

=== วิธีแก้
เพิ่มคลาส `BatchPublisher` ใน `scripts/edge_bridge.py` รวบส่งทีละ 25 ข้อความ (หรือ flush ทุก 100 ms) ด้วย `ThreadPoolExecutor` 4 เธรด และรองรับการดึง Token จาก GCE Metadata Server อัตโนมัติสำหรับ Client 2 โดยไม่ต้องเก็บไฟล์คีย์

== Infrastructure as Code (แยก 2 State)

1. `terraform/` (Phase 1--4): จัดการ VPC `sda-iot-vpc`, Subnet `10.10.0.0/24`, IAP SSH Firewall, VM หลัก, Pub/Sub, Cloud Function, Secret Manager, GCS Backup และ Snapshot
2. `terraform-v2/` (Phase 5): แยก state อิสระ อ่าน VPC และ Pub/Sub เดิมผ่าน `data` source เพื่อสร้าง Zonal GKE Cluster (ฟรีค่า Control Plane), `sda-iot-client-vm` และ Cloud Monitoring โดยไม่ทับของเดิม

== หน้าที่ของแต่ละบริการบน Google Cloud Platform

#figure(
  block(width: 100%)[
    #set text(size: 8.6pt)
    #table(
      columns: (1.35fr, 0.95fr, 2.7fr),
      inset: (x: 5pt, y: 4.5pt),
      align: (left, left, left),
      table.header([*Google Cloud Service*], [*หมวดงาน*], [*หน้าที่ในโครงงานนี้*]),
      [Compute Engine (GCE)], [Compute / VM], [รัน `sda-iot-vm` (ระบบหลัก Phase 1--4), `sda-iot-client-vm` (Client 2 ช่วยยิงโหลด IoT) และตั้ง Disk Snapshot รายวัน],
      [Google Kubernetes Engine (GKE)], [Container / K8s], [รันคลัสเตอร์ `sda-iot-gke` แบบ Zonal (ฟรี Control Plane) จัดการ ThingsBoard Microservices 17 Pods, HPA และ Cluster Autoscaler (1--3 Nodes)],
      [Cloud Load Balancing], [Networking / LB], [สร้าง Network LB (`tb-router-lb`, IP `136.85.124.55`) กระจายทราฟฟิกเข้า GKE พร้อมตรวจสุขภาพ Pod],
      [Cloud Pub/Sub], [Messaging], [เป็นคิวกลาง (`topic: telemetry`) รับข้อความจาก Edge Bridge ทั้ง 2 เครื่อง กันข้อมูลหล่นเวลาทราฟฟิกพุ่งแล้วส่งต่อให้ Cloud Function],
      [Cloud Functions Gen 2 / Cloud Run], [Serverless], [รันฟังก์ชัน Python ตรวจความถูกต้องของ JSON 7 ค่า แล้วส่งเข้า ThingsBoard ขยายตัวอัตโนมัติ 0--10 instances และหดเป็น 0 เมื่อว่าง],
      [Cloud Build & Artifact Registry], [Build / Image], [สร้างและเก็บคอนเทนเนอร์อิมเมจของ Cloud Function Gen 2 อัตโนมัติตอนรัน Terraform],
      [Secret Manager], [Security], [เก็บรหัสผ่าน PostgreSQL (`sda-iot-pg-password`) และโทเคนอุปกรณ์ (`sda-iot-device-tokens`) แบบเข้ารหัส ไม่วางรหัสใน Git],
      [Cloud Storage (GCS)], [Storage / Backup], [เก็บไฟล์สำรองฐานข้อมูล `.sql.gz` ของทั้ง GKE และ VM บน Private Bucket (ลบไฟล์เก่าอัตโนมัติหลัง 7 วัน) และเก็บซอร์สของ Cloud Function],
      [VPC & Cloud Firewall], [Networking], [สร้างเครือข่ายส่วนตัว `sda-iot-vpc` (`10.10.0.0/24`) ตั้งกฎ Fail-Closed เปิดเฉพาะพอร์ตที่จำเป็น (`:443`, `:8883`) และปิด `:22` สาธารณะ],
      [IAP & Cloud IAM], [Access Control], [บังคับ SSH ผ่าน IAP (`35.235.240.0/20`) เท่านั้น และแยกสิทธิ์ Service Account 5 ตัวตามหลัก Least Privilege],
      [Cloud Monitoring & Logging], [Observability], [แสดง Dashboard กราฟสด 12 แผง, ตรวจ Uptime (`/healthz`), ส่งแจ้งเตือน 3 เงื่อนไข (Alert Policies) และรวม Log ทุกบริการ],
      [Cloud Billing & Budgets], [FinOps], [คุมงบประมาณ 600 บาท พร้อมแจ้งเตือนที่ 50%, 90% และ 100% เพื่อคุมค่าใช้จ่ายจริง],
    )
  ],
  caption: [สรุปหน้าที่ของบริการ Google Cloud Platform ทั้ง 12 รายการที่ใช้ในโครงงาน],
)

== Kubernetes Microservices (Option B บน GKE)

แยก ThingsBoard CE 4.3.1.9 ออกเป็น 7 ไฟล์ใน `k8s/` เพื่อขยายตัวอิสระโดยแคชไม่ตีกัน:
- ฐานข้อมูลและคิวกลาง: PostgreSQL 16 (PVC 10 GiB), Redis 7, ZooKeeper 3.9, Apache Kafka 3.8.1 (KRaft)
- บริการย่อย: `tb-node` (Core + Rule Engine), `tb-http-transport` (:8081), `tb-mqtt-transport` (:1883), `tb-web-ui` (:8090), `tb-js-executor`
- ตัวแยกเส้นทาง (`tb-router`): `/api/v1/*` -> HTTP Transport, `/api/*` และ WS -> `tb-node`, `/` -> Web UI, TCP `:1883` -> MQTT Transport

#figure(
  image("images/02_live_gke.png", width: 100%),
  caption: [แผนผัง Pod จริงทั้ง 17 ตัวบน GKE Worker Node 3 เครื่อง พร้อมหน้าที่ของแต่ละบริการย่อย],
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
= ขั้นตอนการติดตั้งและพัฒนา

== Phase 0--2: ระบบฐานบนเครื่อง, VM บน Cloud และ Pub/Sub

1. ตั้งค่า environment และทดสอบ local stack:
```bash
make setup
make up
make test-functional
```
2. สร้าง VM `sda-iot-vm`, Pub/Sub topic `telemetry` และ Cloud Function Gen 2 ด้วย `make deploy`
3. ทดสอบยิงจาก Edge Mosquitto ผ่าน `make edge-up` และ `make edge-bridge`

=== ปัญหาที่พบ (macOS Docker)
Docker Desktop บน macOS ไม่อนุญาตให้ bind-mount ไฟล์ `edge/mosquitto.conf` จากใต้โฟลเดอร์ `Desktop`

=== วิธีแก้
เพิ่ม fallback ใน `Makefile` (`edge-up`) ส่ง config ผ่าน environment variable เข้าคอนเทนเนอร์ `eclipse-mosquitto:2` แทนเมื่อ mount ไม่ผ่าน

#figure(
  image("images/03_pubsub.png", width: 90%),
  caption: [Topic `telemetry` และ Subscription บน Google Cloud Pub/Sub],
)

== Phase 3--4: TLS 1.3, แยกสิทธิ์ผู้ใช้ (RBAC), Alarm และ Backup

1. ปิดพอร์ตธรรมดา (`8080`, `1883`) ไว้ที่ `127.0.0.1` ด้วย `compose.cloud.yaml` แล้วให้ Nginx ถือใบรับรอง Let's Encrypt บน `iot.jirakornsukmee.com` (`:443`, `:8883`)
2. สร้างบัญชีแยกสิทธิ์ด้วย `make setup-customers` ให้ `user1@sda.local` เห็นเฉพาะ `iot-sensor-01`
3. สร้างกฎแจ้งเตือนอุณหภูมิ > 35 C ด้วย `make setup-alarm` และระบบสำรองข้อมูลด้วย `terraform/recovery.tf` (`make backup`, `make gvm-snapshot`)

=== ปัญหาที่พบ (RBAC และ Dashboard)
- ตอนแรกตั้งชื่อ Customer ว่า `Customer A` ซึ่งไปชนกับข้อมูลเดโม ทำให้ User 1 เห็นอุปกรณ์เดโมติดมาด้วย
- ทุกครั้งที่รัน simulator ใหม่ ฟังก์ชัน `build_dashboard_payload()` ล้างค่า `assignedCustomers` ทิ้ง ทำให้ User 1 เข้า Dashboard แล้วติด `HTTP 403`

=== วิธีแก้
เปลี่ยนชื่อ Customer เป็น `SDA Customer 1` และแก้ `simulator/thingsboard.py` ให้คงรายการ `assignedCustomers` เดิมไว้ทุกครั้ง พร้อมเขียน unit test ตรวจซ้ำ

== Phase 5: ติดตั้ง GKE Microservices, Client VM 2 และ Cloud Monitoring

คำสั่งหลักสำหรับขึ้นระบบ Phase 5 ทั้งหมด:

```bash
# 1. สร้าง GKE, Client VM 2 และ Cloud Monitoring (แยก state)
make v2-tf-init && make v2-tf-validate && make v2-apply

# 2. เชื่อม kubectl และติดตั้ง ThingsBoard Microservices + HPA + LB
gcloud container clusters get-credentials sda-iot-gke \
  --zone=asia-southeast1-b --project=sda-iot-240-229-042-098-135
GCP_PROJECT_ID=sda-iot-240-229-042-098-135 make k8s-deploy

# 3. ซิงก์ Device Token 20 เครื่อง และสลับท่อ Pub/Sub มายัง GKE
make v2-demo-pubsub
```

=== ปัญหาที่พบตอน deploy GKE จริงและวิธีแก้
1. *Debian 12 ไม่มีแพ็กเกจ `docker-compose-v2`:* แก้ startup script ใน `terraform-v2/main.tf` เป็น `docker.io` และ `make`
2. *`tb-web-ui` ฟังพอร์ต 8090 ไม่ใช่ 8080:* แก้ `targetPort` และ probe ใน `k8s/04-tb-microservices.yaml` เป็น `8090`
3. *Transport pods ขาด `/config/logback.xml`:* เพิ่ม `ConfigMap` (`tb-transport-config`) mount เข้า `/config` ของทั้ง `tb-http-transport` และ `tb-mqtt-transport`

ส่วนความปลอดภัยใน `scripts/k8s_deploy.sh` เราเลี่ยงการส่งรหัส DB ผ่าน `--from-literal` (กันหลุดใน `ps`) โดยเขียนลงไฟล์ temp สิทธิ์ `0600` ส่งผ่าน `--from-file` แล้วลบออกทันทีด้วย `trap`

// =============================================================================
// บทที่ 4
// =============================================================================
= ผลการทดสอบระบบ

== ผล Unit Tests และ Validation

- `make test-unit` ผ่านครบทั้ง 8 suite (58+ เคส, 0 fail): `test_simulator`, `test_configure_access`, `test_functions`, `test_edge_bridge`, `test_security`, `test_recovery`, `test_customers`, `test_phase5_v2`
- `make tf-validate` และ `make v2-tf-validate` ผ่านทั้งคู่ (`Success! The configuration is valid.`)
- ตรวจสอบไฟล์ YAML ใน `k8s/` ด้วย PyYAML ผ่านครบ 27 Kubernetes resources

== ผล Serverless Autoscaling (Cloud Run)

ทดสอบยิงโหลดพร้อมกันจาก 2 Edge Clients (`Laptop` + `sda-iot-client-vm`, รวม 20 เซนเซอร์ พุ่งสูงสุด ~220 ข้อความ/วินาที) ผ่าน `Edge Bridge -> Pub/Sub -> Cloud Function Gen 2` พบว่า Cloud Run ขยายจาก `0 -> 10` instances อัตโนมัติเพื่อระบายคิวอย่างรวดเร็ว และหดกลับเป็น `0` เมื่อหยุดส่ง

#figure(
  image("images/04_cloud_run_autoscale.png", width: 94%),
  caption: [Cloud Run ขยายตัวจาก 0 เป็น 10 instances อัตโนมัติระหว่างยิงโหลด 2 Clients เข้า GKE],
)

== ผล GKE Microservices, HPA, Cluster Autoscaler และ Self-Healing

1. *Deploy และ Node Auto-Scaling บน GKE:* Pod ขึ้น `1/1 Running` ครบ 17 ตัว, Cluster Autoscaler ขยาย Worker Node จนครบ `3` เครื่อง (รวมทั้งโปรเจกต์ 5 VMs รันพร้อมกันบน GCP) และเข้าถึงผ่านโดเมน `https://iot.jirakornsukmee.com` (`HTTP/2 200`, `x-upstream-addr: 136.85.124.55:80`)
2. *Dual-Client Load Test:* ยิงโหลด 20 เซนเซอร์จากทั้ง Laptop และ `sda-iot-client-vm` พร้อมกัน (อัตราข้อความเข้า Pub/Sub สูงสุด ~220 msg/s และยิงเข้า GKE ~175 HTTP req/s) ดัน `tb-http-transport-hpa` ขยายจาก `2 -> 6` Pods และ `tb-mqtt-transport-hpa` ขยายเต็ม `2 -> 4` Pods (`160%/60%`)
3. *Pod Self-Healing:* สั่งลบ `tb-http-transport-58959df9bc-qb4fj` กลางการยิงโหลด หน้าเว็บผ่าน LoadBalancer ยังตอบ `HTTP/1.1 200 OK` ตลอดเวลา และ Kubernetes สร้าง Pod ตัวใหม่ (`...-55s56`) ขึ้นมา `1/1 Running` แทนอัตโนมัติ

#figure(
  image("images/17_gke_5_vms.png", width: 94%),
  caption: [เครื่อง VM ทั้ง 5 ตัวบน Google Compute Engine (3 Auto-Scaled GKE Worker Nodes, Client VM 2 และ Hybrid LB VM)],
)

#figure(
  image("images/05_cloud_monitoring_gke.jpg", width: 96%),
  caption: [Cloud Monitoring Dashboard 12 กราฟ แสดงทราฟฟิก ~220 msg/s, 175 req/s, Cloud Run 0->10, K8s HPA Pod Count, เส้นทริกเกอร์ 60% และ 3 GKE Nodes],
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

== ผลแยกสิทธิ์ผู้ใช้ (Multi-User RBAC)

- Admin (`tenant@thingsboard.org`): เห็นเซนเซอร์ครบทุกตัว, Alarm และเมนูจัดการระบบ
- Customer (`user1@sda.local`): เห็นเฉพาะ `iot-sensor-01` และถูกปฏิเสธด้วย `HTTP 403` เมื่อยิงเข้าอุปกรณ์อื่นหรือ `POST /api/device`

#photo_grid(cols: 2, (
  figure(image("images/06_admin_dashboard.png", width: 100%), caption: [หน้า Dashboard ฝั่ง Admin เห็นครบทุกตัว]),
  figure(image("images/07_user1_dashboard.png", width: 100%), caption: [หน้า Dashboard ฝั่ง User 1 เห็นเฉพาะ `iot-sensor-01`]),
))

== ผลระบบแจ้งเตือน (ThingsBoard Alarm และ Google Cloud Alerts)

ระบบมีการแจ้งเตือน 3 ระดับ ครอบคลุมทั้งฝั่งอุปกรณ์ IoT, โครงสร้างพื้นฐานบน Cloud และงบประมาณ:

1. *ฝั่งอุปกรณ์ IoT (ThingsBoard):* รัน `make setup-alarm` ส่งค่า 40.0 C -> เกิด CRITICAL Alarm ทันทีบนหน้าเว็บ และเมื่อส่งค่า <= 35.0 C สถานะเคลียร์กลับเป็นปกติอัตโนมัติ
2. *ฝั่งโครงสร้างพื้นฐาน (Google Cloud Monitoring):* สร้างผ่าน `terraform-v2/monitoring.tf` รวม 3 กฎ ได้แก่ แจ้งเตือนเมื่อ Uptime Check (`/healthz`) ของ GKE LB ล่มเกิน 2 นาที, เมื่อ GKE Worker Node CPU > 70% นาน 2 นาที และเมื่อคิว Pub/Sub ค้างเกิน 500 ข้อความนาน 2 นาที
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
  image("images/13_iam_roles.png", width: 82%),
  caption: [สิทธิ์บัญชีสมาชิกและ Service Account บน IAM (ปิดบังอีเมลส่วนตัว)],
)

== การสำรองและกู้คืนข้อมูล (3 ระดับ)

1. *ระดับ Container / Pod:* Docker `restart: unless-stopped` (ผ่านเทสต์ kill PID 1 Postgres) และ K8s Self-Healing
2. *ระดับฐานข้อมูล:* `scripts/backup` (`make backup` และ `make k8s-backup`) ทำ `pg_dump` บีบอัด `.sql.gz` จากทั้ง GKE (`postgres-0`, 23.41 MiB) และ VM ขึ้น GCS Private Bucket (เก็บ 7 วัน) และกู้คืนด้วย `scripts/restore`
3. *ระดับดิสก์และเซิร์ฟเวอร์:* GCE Disk Snapshot รายวัน (เก็บ 3 วัน) + สั่งถ่ายเฉพาะกิจขนาด 3.49 GB (`make gvm-snapshot`) คู่กับเครื่องสำรองบน PSU Proxmox VE

#photo_grid(cols: 2, (
  figure(image("images/21_gcs_k8s_backup.png", width: 100%), caption: [สำรองฐานข้อมูล GKE PostgreSQL (`.sql.gz`, 23.41 MiB) ขึ้น GCS Private Bucket]),
  figure(image("images/11_snapshot.png", width: 100%), caption: [GCE Disk Snapshot ขนาด 3.49 GB สำหรับกู้คืนเครื่อง VM]),
))

== การคุมต้นทุน (FinOps)

- ตั้ง Budget Alert 600 บาท (เตือนที่ 50%, 90%, 100%) ใช้จริงใน Phase 1--4 เพียง `15.30` บาท (2.5%)
- เลือก Zonal GKE (ฟรี Control Plane), Cloud Run Scale-to-Zero (`min=0`) และสั่งปิด VM ด้วย `make gvm-down`
- หลังจบการทดสอบ Phase 5 สั่ง `make k8s-destroy` และ `make v2-destroy` ลบครบ 24 resources ตรวจซ้ำบน GCP แล้วไม่พบ VM, GKE, LB หรือ Disk ค้างกินเครดิต

#figure(
  image("images/12_finops_budget.png", width: 68%),
  caption: [สรุปค่าใช้จ่ายจริงบน GCP Billing (15.30 บาท จากงบ 600.00 บาท)],
)

// =============================================================================
// บทที่ 6
// =============================================================================
= สรุปผลและตารางเกณฑ์ประเมิน (Rubric)

ระบบทำงานได้ครบทุกส่วนตามโครงสร้าง Hybrid Cloud IoT ตั้งแต่ตัวจำลอง 2 เครื่อง, Pub/Sub + Cloud Function, GKE Microservices (17 Pods / 3 Nodes / 4 HPAs), Hybrid Failover ร่วมกับ PSU Proxmox VE, แยกสิทธิ์ Admin/User 1, แจ้งเตือนทั้งฝั่ง ThingsBoard และ Cloud Monitoring ไปจนถึง Backup/Snapshot และ FinOps

#figure(
  block(width: 100%)[
    #set text(size: 8.8pt)
    #table(
      columns: (1.0fr, 3.6fr, 0.5fr),
      inset: (x: 5pt, y: 5pt),
      align: (left, left, center),
      table.header([*หมวด*], [*รายการและหลักฐานที่ดำเนินการ*], [*สถานะ*]),
      [Category I (3%)], [Docker, Cloud Function, Cloud Build/Cloud Run, VM (sda-iot-vm + Client VM 2), Proxmox (Node 2)], [ครบ],
      [Category II (3%)], [Terraform (V1 + V2), Dockerfile (edge/Dockerfile), YAML (Compose + 7 ไฟล์ k8s/), Git, Makefile], [ครบ],
      [Category III (3%)], [Pub/Sub (BatchPublisher), K8s (GKE 17 Pods / 3 Nodes), Autoscaling (Cloud Run + HPA + Cluster), LB (Network LB + Hybrid LB)], [ครบ],
      [Category IV (3%)], [Snapshot (3.49 GB), Backup (GCS 23.41 MiB), Monitoring (7 metrics + Cloud Monitoring 12 กราฟ), Alert (Alarm >35 C + 3 Cloud Alerts + Uptime + Budget), IAM (5 SAs), Security (TLS 1.3 + IAP)], [ครบ],
      [Category V (3%)], [Hybrid Clouds (GCP + Proxmox), Multiusers (IAM + Admin/User 1 403), IoTs, Multithreading, Parallel Programming, Concurrency, FinOps (15.30 / 600 บาท)], [ครบ],
      [Category VI (3%)], [Secret Manager, Pixi Locked Env, IAP-Only SSH, Locust Load Test และ 8 Unit Test Suites], [ครบ],
    )
  ],
  caption: [สรุปความครอบคลุมตามเกณฑ์รายวิชา 240-229 (Sec 02, กลุ่ม 7: Docky)],
)
