#pragma once

// zlib 1.2.11 minizip calls WINAPI_FAMILY_ONE_PARTITION, which newer
// Windows SDK headers no longer define. Desktop builds must not enable
// the minizip WinRT path.
#ifndef WINAPI_FAMILY_ONE_PARTITION
#define WINAPI_FAMILY_ONE_PARTITION(PartitionSet, Partition) 0
#endif

// The header is force-included in projects that also compile C sources.
// C compilations must not see C++ standard headers.
#ifdef __cplusplus

// Qt 5.12 headers call stdext::make_checked_array_iterator and
// stdext::make_unchecked_array_iterator. Visual Studio 2026 removed those
// non-standard STL helpers. Plain pointers keep the Qt header calls valid.
#if defined(_MSC_VER) && _MSC_VER >= 1950

#include <cstddef>

namespace stdext
{
template <class T>
inline T* make_unchecked_array_iterator(T* it) noexcept
{
	return it;
}

template <class T>
inline T* make_checked_array_iterator(T* it, std::size_t) noexcept
{
	return it;
}
}

#endif

#endif // __cplusplus
