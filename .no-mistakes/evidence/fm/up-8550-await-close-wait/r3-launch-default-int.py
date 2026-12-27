# start a command with default INT/QUIT, which shell background jobs would ignore
import os,signal,sys
signal.signal(signal.SIGINT,signal.SIG_DFL); signal.signal(signal.SIGQUIT,signal.SIG_DFL)
os.execvp(sys.argv[1],sys.argv[1:])
