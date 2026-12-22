--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The buffers of crypto calls, for the sensitive test (see sensitive.sh).

local aead   = require("crypto").aead
local secret = require("tests.runtime.sensitive_secret")

local SIZE    <const> = 1024
local AAD     <const> = 256
local TAG     <const> = 16
local KEY     <const> = "0123456789abcdef"
local IV      <const> = "abcdefghijkl"
local FORGED  <const> = string.rep("\0", TAG)
local REFUSED <const> = "EBADMSG"

secret.protect()

local gcm = aead("gcm(aes)")
gcm:setkey(KEY)
gcm:setauthsize(TAG)

local rows = {}

function rows.result()
	local ciphertext = gcm:encrypt(IV, secret.new("result", SIZE))
	assert(gcm:decrypt(IV, ciphertext) == secret.new("result", SIZE), "decrypt gave another plaintext")
end

function rows.past()
	assert(#gcm:encrypt(IV, "", secret.new("past", AAD)) == TAG, "encrypt gave more than the tag")
end

function rows.failed()
	local plaintext, err = gcm:decrypt(IV, FORGED, secret.new("failed", AAD))
	assert(plaintext == nil and err == REFUSED, "a forged tag was not refused")
end

secret.free(rows)

