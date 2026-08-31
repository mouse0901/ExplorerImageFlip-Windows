#pragma once

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>

// {608272A3-E666-4630-AC34-561C6DFCE27A}
extern const CLSID CLSID_ImageFlipHorizontal;

// {B62A3463-9FB1-47EB-8C28-CB8C5BF95475}
extern const CLSID CLSID_ImageFlipVertical;

enum class FlipDirection
{
    Horizontal,
    Vertical,
};
