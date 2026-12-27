# Writes the shaders and network descriptions as C strings.
#   cmake -DOUT=embedded.h -DDIR=<this folder> -P embed.cmake
set(text "#pragma once\n")
file(GLOB files ${DIR}/shaders/*.comp ${DIR}/*.param)
list(SORT files)
foreach(file IN LISTS files)
  file(RELATIVE_PATH name ${DIR} ${file})
  string(REGEX REPLACE "^shaders/" "" name ${name})
  string(REGEX REPLACE "[.-]" "_" name ${name})
  file(READ ${file} bytes HEX)
  string(REGEX REPLACE "(..)" "0x\\1," bytes "${bytes}")
  string(APPEND text "static const char ${name}[] = {${bytes}0};\n")
endforeach()
file(WRITE ${OUT} "${text}")
