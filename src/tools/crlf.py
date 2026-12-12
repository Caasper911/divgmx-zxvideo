# copy a text file with CRLF line ends (Windows .bat / .txt of the kit): crlf.py <src> <dst>
import sys
data = open(sys.argv[1], 'rb').read().replace(b'\r\n', b'\n').replace(b'\n', b'\r\n')
open(sys.argv[2], 'wb').write(data)
