#!/bin/zsh
# 自作素材: カメラ JPG 相当（豊富な EXIF/IPTC/XMP + サムネイル + ICC）、HEIC、偽 RAW、Lightroom 形式サイドカー
set -e
out=$1; stem=$2; PY=$3
mkdir -p $out
$PY -I -c "
from PIL import Image, ImageCms
im = Image.new('RGB',(320,240))
px = im.load()
for x in range(320):
    for y in range(240): px[x,y] = (x%256, y%256, (x*y)%256)
icc = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB')).tobytes()
im.save('$out/$stem.JPG', quality=92, icc_profile=icc)
im.resize((160,120)).save('$out/.thumb.jpg', format='JPEG')
"
exiftool -q -overwrite_original \
  -Make=SONY -Model=ILCE-7M4 -SerialNumber=1234567 -LensModel="FE 24-70mm F2.8 GM II" -LensSerialNumber=98765 \
  -DateTimeOriginal="2026:06:01 10:00:00" -CreateDate="2026:06:01 10:00:00" -ModifyDate="2026:06:01 10:00:00" \
  -OffsetTime="+09:00" -OffsetTimeOriginal="+09:00" -OffsetTimeDigitized="+09:00" \
  -SubSecTime=123 -SubSecTimeOriginal=123 -SubSecTimeDigitized=123 \
  -ISO=400 -ExposureTime=1/250 -FNumber=2.8 -FocalLength=35 -FocalLengthIn35mmFormat=35 -ExposureCompensation=-0.7 \
  -Orientation#=6 -ColorSpace#=1 -ImageUniqueID=0123456789abcdef0123456789abcdef \
  -GPSLatitude=35.658581 -GPSLatitudeRef=N -GPSLongitude=139.745433 -GPSLongitudeRef=E \
  -GPSAltitude=42.5 -GPSAltitudeRef#=0 -GPSTimeStamp="01:00:00" -GPSDateStamp="2026:06:01" \
  -Artist="Taro Yamada" -Copyright="(c) Taro" -ImageDescription="test shot" \
  "-ThumbnailImage<=$out/.thumb.jpg" \
  -IPTC:Keywords=street -IPTC:Keywords=tokyo -IPTC:City=Minato \
  -XMP-dc:Subject=street -XMP-dc:Subject=tokyo -XMP-lr:HierarchicalSubject="place|tokyo" \
  -XMP-xmp:Rating=4 -XMP-xmp:Label=Red -XMP-crs:Exposure2012=+0.50 -XMP-crs:Temperature=5200 \
  $out/$stem.JPG
# HEIC（CLI の対象外のはず）
sips -s format heic $out/$stem.JPG --out $out/${stem}H.HEIC >/dev/null
exiftool -q -overwrite_original -tagsFromFile $out/$stem.JPG -all:all $out/${stem}H.HEIC
# 偽 RAW（中身は JPEG。CLI が RAW 本体を書き換えないことの確認用）
cp $out/$stem.JPG $out/$stem.ARW
# Lightroom 形式のサイドカー
cat > $out/$stem.xmp <<XMP
<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
<rdf:Description rdf:about="" xmlns:exif="http://ns.adobe.com/exif/1.0/" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:lr="http://ns.adobe.com/lightroom/1.0/" xmlns:tiff="http://ns.adobe.com/tiff/1.0/"
 exif:GPSLatitude="35,39.51486N" exif:GPSLongitude="139,44.72598E" exif:DateTimeOriginal="2026-06-01T10:00:00.123+09:00" tiff:Orientation="6"
 crs:Version="16.0" crs:Exposure2012="+0.50" crs:Contrast2012="+10" crs:HasSettings="True" xmp:Rating="5" xmp:Label="Green">
 <dc:subject><rdf:Bag><rdf:li>street</rdf:li><rdf:li>tokyo</rdf:li></rdf:Bag></dc:subject>
 <lr:hierarchicalSubject><rdf:Bag><rdf:li>place|tokyo</rdf:li></rdf:Bag></lr:hierarchicalSubject>
</rdf:Description></rdf:RDF></x:xmpmeta>
XMP
