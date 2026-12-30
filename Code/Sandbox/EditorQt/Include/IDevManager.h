// Copyright 2016-2021 Crytek GmbH / Crytek Group. All rights reserved.

#pragma once

struct IDevManager
{
	virtual ~IDevManager() {}
	virtual bool HasValidDefaultLicense() const = 0;
};

class CDevManager : public IDevManager
{
public:
	CDevManager() {}

	// Sandbox no longer uses the legacy CRYENGINE Launcher license check.
	bool HasValidDefaultLicense() const override { return true; }
};
