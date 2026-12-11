# CMake only turns rpaths on for Apple after asking a Mac its version: on Linux it has to be told
foreach(lang C CXX OBJC OBJCXX)
    set(CMAKE_SHARED_LIBRARY_RUNTIME_${lang}_FLAG "-Wl,-rpath,")
    set(CMAKE_SHARED_LIBRARY_RUNTIME_${lang}_FLAG_SEP "")
endforeach()
