#!/usr/bin/env bash
# Makes a small DVD with a menu of two buttons and two interlaced titles (20
# and 12 seconds) for example/integration_test/disc_menu_test.dart.
# The menu's buttons are in the second subpicture stream, as on some discs.
# Needs ffmpeg, dvdauthor (with spumux) and ImageMagick.
#   tool/make_menu_dvd.sh OUTPUT_DIRECTORY
set -euo pipefail
out="$(mkdir -p "$1" && cd "$1" && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
cd "$work"
enc="-target pal-dvd -aspect 4:3"
ffmpeg -v error -y -f lavfi -i "color=navy:s=720x576:r=25:d=6,drawbox=x=100:y=100:w=200:h=100:color=red:t=fill,drawbox=x=400:y=350:w=200:h=100:color=green:t=fill" -f lavfi -i "sine=220:r=48000:d=6" $enc menu0.mpg
for i in 1 2; do len=$((i==1?20:12)); ffmpeg -v error -y -f lavfi -i "testsrc2=s=720x576:r=50:d=$len,tinterlace=interleave_top,setfield=tff" -f lavfi -i "sine=$((i*440)):r=48000:d=$len" $enc -flags +ilme+ildct -top 1 t$i.mpg; done
convert -size 720x576 xc:none +antialias -fill none -stroke yellow -strokewidth 6 -draw "rectangle 100,100 299,199" -draw "rectangle 400,350 599,449" -type palette -colors 3 hi.png
cat > spu.xml <<X
<subpictures><stream><spu start="00:00:00.00" force="yes" highlight="hi.png" select="hi.png"><button name="a" x0="100" y0="100" x1="300" y1="200" right="b" down="b"/><button name="b" x0="400" y0="350" x1="600" y1="450" left="a" up="a"/></spu></stream></subpictures>
X
spumux -m dvd -s 1 spu.xml < menu0.mpg > menu.mpg
cat > d.xml <<X
<dvdauthor dest="disc"><vmgm><menus><video format="pal"/><pgc entry="title"><vob file="menu.mpg" pause="inf"/><button name="a">jump title 1;</button><button name="b">jump title 2;</button></pgc></menus></vmgm><titleset><titles><video format="pal"/><pgc><vob file="t1.mpg" chapters="0,5,10"/><post>call vmgm menu;</post></pgc><pgc><vob file="t2.mpg"/><post>call vmgm menu;</post></pgc></titles></titleset></dvdauthor>
X
VIDEO_FORMAT=PAL dvdauthor -x d.xml
rm -rf "$out/disc"; mv disc "$out/disc"
