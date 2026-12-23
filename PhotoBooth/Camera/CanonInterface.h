//  The parts of Canon's EDSDK that this app uses, described in our own words so
//  that Canon's licensed files can stay out of this repository.
//
//  Swift can't describe C structures to a C library by itself, so this small C
//  header does it. Names starting with "Eds" match Canon's manual.

#ifndef CanonInterface_h
#define CanonInterface_h

#include <stdint.h>

// Canon hands out "references": claim tickets for a camera, a photo or a block of
// memory. We never look inside one, we only hand it back to Canon's code.
typedef void *CanonRef;
typedef uint32_t CanonError;

#pragma pack(push, 8)
typedef struct {
    char portName[256];
    char deviceDescription[256];
    uint32_t deviceSubType;
    uint32_t reserved;
} CanonDeviceInfo;

typedef struct {
    uint64_t size;
    int32_t isFolder;
    uint32_t groupID;
    uint32_t option;
    char fileName[256];
    uint32_t format;
    uint32_t dateTime;
} CanonFileInfo;

typedef struct {
    int32_t freeClusters;
    int32_t bytesPerSector;
    int32_t reset;
} CanonCapacity;
#pragma pack(pop)

// Functions that Canon's code calls when the camera has news.
typedef CanonError (*CanonObjectHandler)(uint32_t event, CanonRef object, void *context);
typedef CanonError (*CanonStateHandler)(uint32_t event, uint32_t parameter, void *context);

// Functions that we call.
typedef CanonError (*CanonInitializeSDK)(void);
typedef CanonError (*CanonTerminateSDK)(void);
typedef uint32_t   (*CanonRelease)(CanonRef object);
typedef CanonError (*CanonGetCameraList)(CanonRef *list);
typedef CanonError (*CanonGetChildCount)(CanonRef object, uint32_t *count);
typedef CanonError (*CanonGetChildAtIndex)(CanonRef object, int32_t index, CanonRef *child);
typedef CanonError (*CanonGetDeviceInfo)(CanonRef camera, CanonDeviceInfo *info);
typedef CanonError (*CanonOpenSession)(CanonRef camera);
typedef CanonError (*CanonCloseSession)(CanonRef camera);
typedef CanonError (*CanonSendCommand)(CanonRef camera, uint32_t command, int32_t parameter);
typedef CanonError (*CanonGetPropertyData)(CanonRef object, uint32_t property, int32_t parameter, uint32_t size, void *data);
typedef CanonError (*CanonSetPropertyData)(CanonRef object, uint32_t property, int32_t parameter, uint32_t size, const void *data);
typedef CanonError (*CanonSetCapacity)(CanonRef camera, CanonCapacity capacity);
typedef CanonError (*CanonCreateMemoryStream)(uint64_t size, CanonRef *stream);
typedef CanonError (*CanonGetPointer)(CanonRef stream, void **pointer);
typedef CanonError (*CanonGetLength)(CanonRef stream, uint64_t *length);
typedef CanonError (*CanonCreateEvfImageRef)(CanonRef stream, CanonRef *image);
typedef CanonError (*CanonDownloadEvfImage)(CanonRef camera, CanonRef image);
typedef CanonError (*CanonGetDirectoryItemInfo)(CanonRef file, CanonFileInfo *info);
typedef CanonError (*CanonDownload)(CanonRef file, uint64_t size, CanonRef stream);
typedef CanonError (*CanonDownloadComplete)(CanonRef file);
typedef CanonError (*CanonDownloadCancel)(CanonRef file);
typedef CanonError (*CanonSetObjectEventHandler)(CanonRef camera, uint32_t event, CanonObjectHandler handler, void *context);
typedef CanonError (*CanonSetCameraStateEventHandler)(CanonRef camera, uint32_t event, CanonStateHandler handler, void *context);

#endif
