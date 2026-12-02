# BookPrice Watch

แอป macOS สำหรับติดตามราคาซื้อหนังสือฉบับ Kindle ใน Amazon.com Wishlist ของคุณ

[ดาวน์โหลด BookPrice Watch จาก GitHub Releases](https://github.com/jarukitboonkerd-ops/bookprice-watch/releases)

## เริ่มติดตาม

1. แตกไฟล์ `BookPrice-Watch-macOS.zip` แล้วเปิด **BookPrice Watch.app** แอปต้องการ macOS 13 ขึ้นไป
2. เปิด Amazon.com Wishlist แล้วเลือก **Invite → View only → Copy link** วางลิงก์ในแอปแล้วกด **เริ่มติดตาม**
3. กด **ทดสอบแจ้งเตือน** แล้วอนุญาตการแจ้งเตือนเมื่อ macOS ถาม หากเคยปฏิเสธ ให้เปิดที่ **System Settings → Notifications → BookPrice Watch**

แอปเช็กทุก 6 ชั่วโมงขณะเปิดอยู่และ Mac ออนไลน์ ปิดหน้าต่างได้โดยแอปยังทำงานจากไอคอนรูปหนังสือบนแถบเมนู กด **เช็กตอนนี้** เพื่อดูผลโดยไม่ต้องรอรอบถัดไป แอปจะเช็กเมื่อเปิดใหม่หากเลยกำหนดตรวจไปแล้ว

รอบแรกบันทึกราคาเริ่มต้น เมื่อราคาลดลง แอปจะแจ้งราคาเดิม ราคาใหม่ และราคาต่ำสุดที่เคยบันทึก กดที่แจ้งเตือนหรือชื่อหนังสือในส่วน **ราคาลดล่าสุด** เพื่อเปิด Amazon

ประวัติราคาเก็บใน `~/Library/Application Support/Kindle Wishlist Tracker/` แอปอ่านเฉพาะฉบับ Kindle ที่เพิ่มลงในลิสต์โดยตรง และรองรับราคาที่แสดงเป็น THB หรือ USD ราคาบนลิสต์ที่แชร์อาจต่างจากราคาตอนล็อกอิน Amazon เล่มที่ไม่มีราคาจะถูกตรวจอีกครั้งในรอบถัดไป

ไฟล์ทดสอบที่เซ็นแบบ ad hoc ยังไม่ได้ผ่าน Apple notarization ดู [คู่มือความปลอดภัยแอปของ Apple](https://support.apple.com/en-us/102445) การเผยแพร่ให้คนทั่วไปควรใช้ [Developer ID และ notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

## Build จากซอร์ส

บน Mac ที่มี Xcode Command Line Tools ให้รัน `bash macOS/build.sh` จากโฟลเดอร์นี้ ไฟล์ `.app` และ `.zip` จะอยู่ใน `dist/` ผู้ใช้ไฟล์แอปไม่ต้องติดตั้ง Python หรือเครื่องมือ build

รันเทสต์ Swift ด้วยคำสั่ง `bash macOS/test.sh` สคริปต์ Python เดิมยังทดสอบแยกได้ด้วย `python3 -B -m unittest discover -v`
