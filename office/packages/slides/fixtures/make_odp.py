"""Writes a flat ODP (fodp) that LibreOffice converts to pptx."""
import sys

out = sys.argv[1]
xml = '''<?xml version="1.0" encoding="UTF-8"?>
<office:document xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"
 xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0"
 xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"
 xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0"
 xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0"
 xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0"
 xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0"
 office:version="1.3" office:mimetype="application/vnd.oasis.opendocument.presentation">
 <office:styles>
  <style:style style:name="orange" style:family="graphic">
   <style:graphic-properties draw:fill="solid" draw:fill-color="#ea580c" draw:stroke="none"/>
  </style:style>
  <style:style style:name="blue" style:family="graphic">
   <style:graphic-properties draw:fill="solid" draw:fill-color="#2563eb" draw:stroke="none"/>
  </style:style>
  <style:style style:name="plain" style:family="graphic">
   <style:graphic-properties draw:fill="none" draw:stroke="none"/>
  </style:style>
 </office:styles>
 <office:automatic-styles>
  <style:style style:name="T1" style:family="text"><style:text-properties fo:font-size="40pt" fo:font-weight="bold" fo:color="#09090b" style:font-name="DejaVu Sans" fo:font-family="'DejaVu Sans'"/></style:style>
  <style:style style:name="T2" style:family="text"><style:text-properties fo:font-size="22pt" fo:color="#3f3f46" fo:font-family="'DejaVu Sans'"/></style:style>
  <style:page-layout style:name="PM1"><style:page-layout-properties fo:page-width="33.867cm" fo:page-height="19.05cm" style:print-orientation="landscape"/></style:page-layout>
  <style:style style:name="dp1" style:family="drawing-page"><style:drawing-page-properties draw:fill="solid" draw:fill-color="#faf7f2"/></style:style>
 </office:automatic-styles>
 <office:master-styles>
  <style:master-page style:name="Default" style:page-layout-name="PM1"/>
 </office:master-styles>
 <office:body><office:presentation>
  <draw:page draw:name="Seite1" draw:master-page-name="Default" draw:style-name="dp1">
   <draw:frame draw:style-name="plain" svg:x="2cm" svg:y="2cm" svg:width="28cm" svg:height="3cm">
    <draw:text-box><text:p><text:span text:style-name="T1">Aus LibreOffice</text:span></text:p></draw:text-box>
   </draw:frame>
   <draw:frame draw:style-name="plain" svg:x="2cm" svg:y="6cm" svg:width="16cm" svg:height="6cm">
    <draw:text-box>
     <text:p><text:span text:style-name="T2">Erster Absatz</text:span></text:p>
     <text:p><text:span text:style-name="T2">Zweiter Absatz mit Umlauten: äöü ß</text:span></text:p>
    </draw:text-box>
   </draw:frame>
   <draw:rect draw:style-name="orange" svg:x="20cm" svg:y="6cm" svg:width="5cm" svg:height="4cm"/>
   <draw:ellipse draw:style-name="blue" svg:x="26cm" svg:y="6cm" svg:width="5cm" svg:height="4cm"/>
  </draw:page>
  <draw:page draw:name="Seite2" draw:master-page-name="Default">
   <draw:frame draw:style-name="plain" svg:x="2cm" svg:y="2cm" svg:width="28cm" svg:height="3cm">
    <draw:text-box><text:p><text:span text:style-name="T1">Zweite Folie</text:span></text:p></draw:text-box>
   </draw:frame>
   <draw:rect draw:style-name="blue" svg:x="2cm" svg:y="7cm" svg:width="29cm" svg:height="1cm"/>
  </draw:page>
 </office:presentation></office:body>
</office:document>
'''
open(f"{out}/libreoffice.fodp", "w").write(xml)
print("ok")
