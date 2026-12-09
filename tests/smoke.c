#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavfilter/avfilter.h>
#include <libavdevice/avdevice.h>
#include <libswscale/swscale.h>
#include <libswresample/swresample.h>
#include <libavutil/avutil.h>
unsigned smoke(void) {
 return avcodec_version() ^ avformat_version() ^ avfilter_version() ^ avdevice_version() ^ swscale_version() ^ swresample_version() ^ avutil_version();
}
