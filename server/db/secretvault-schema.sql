IF OBJECT_ID(N'[__EFMigrationsHistory]') IS NULL
BEGIN
    CREATE TABLE [__EFMigrationsHistory] (
        [MigrationId] nvarchar(150) NOT NULL,
        [ProductVersion] nvarchar(32) NOT NULL,
        CONSTRAINT [PK___EFMigrationsHistory] PRIMARY KEY ([MigrationId])
    );
END;
GO

BEGIN TRANSACTION;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE TABLE [AuditEvents] (
        [Id] bigint NOT NULL IDENTITY,
        [UserId] uniqueidentifier NULL,
        [Type] nvarchar(64) NOT NULL,
        [Ip] nvarchar(64) NULL,
        [Detail] nvarchar(512) NULL,
        [At] datetime2 NOT NULL,
        CONSTRAINT [PK_AuditEvents] PRIMARY KEY ([Id])
    );
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE TABLE [Users] (
        [Id] uniqueidentifier NOT NULL,
        [UserName] nvarchar(64) NOT NULL,
        [AuthHash] nvarchar(256) NOT NULL,
        [ClientSalt] varbinary(64) NOT NULL,
        [KdfParams] nvarchar(128) NOT NULL,
        [WrappedVaultKey] varbinary(256) NOT NULL,
        [RecoveryWrappedVaultKey] varbinary(256) NOT NULL,
        [RecoverySalt] varbinary(64) NOT NULL,
        [RecoveryAuthHash] nvarchar(256) NOT NULL,
        [SecurityQuestion] nvarchar(256) NOT NULL,
        [SecurityAnswerHash] nvarchar(256) NOT NULL,
        [CreatedAt] datetime2 NOT NULL,
        [PasswordChangedAt] datetime2 NOT NULL,
        [FailedAttempts] int NOT NULL,
        [LockoutUntil] datetime2 NULL,
        CONSTRAINT [PK_Users] PRIMARY KEY ([Id])
    );
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE TABLE [Devices] (
        [Id] uniqueidentifier NOT NULL,
        [UserId] uniqueidentifier NOT NULL,
        [Name] nvarchar(100) NOT NULL,
        [PublicKey] varbinary(512) NOT NULL,
        [CreatedAt] datetime2 NOT NULL,
        [LastSeenAt] datetime2 NOT NULL,
        [Revoked] bit NOT NULL,
        CONSTRAINT [PK_Devices] PRIMARY KEY ([Id]),
        CONSTRAINT [FK_Devices_Users_UserId] FOREIGN KEY ([UserId]) REFERENCES [Users] ([Id]) ON DELETE CASCADE
    );
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE TABLE [MfaChallenges] (
        [Id] uniqueidentifier NOT NULL,
        [UserId] uniqueidentifier NOT NULL,
        [TokenHash] varbinary(32) NOT NULL,
        [Step] int NOT NULL,
        [DeviceNonce] varbinary(32) NULL,
        [ExpiresAt] datetime2 NOT NULL,
        [Consumed] bit NOT NULL,
        CONSTRAINT [PK_MfaChallenges] PRIMARY KEY ([Id]),
        CONSTRAINT [FK_MfaChallenges_Users_UserId] FOREIGN KEY ([UserId]) REFERENCES [Users] ([Id]) ON DELETE CASCADE
    );
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE TABLE [PasswordHistory] (
        [Id] bigint NOT NULL IDENTITY,
        [UserId] uniqueidentifier NOT NULL,
        [AuthHash] nvarchar(256) NOT NULL,
        [CreatedAt] datetime2 NOT NULL,
        CONSTRAINT [PK_PasswordHistory] PRIMARY KEY ([Id]),
        CONSTRAINT [FK_PasswordHistory_Users_UserId] FOREIGN KEY ([UserId]) REFERENCES [Users] ([Id]) ON DELETE CASCADE
    );
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE TABLE [RefreshTokens] (
        [Id] uniqueidentifier NOT NULL,
        [UserId] uniqueidentifier NOT NULL,
        [DeviceId] uniqueidentifier NOT NULL,
        [TokenHash] varbinary(32) NOT NULL,
        [Scope] nvarchar(32) NOT NULL,
        [CreatedAt] datetime2 NOT NULL,
        [ExpiresAt] datetime2 NOT NULL,
        [RevokedAt] datetime2 NULL,
        CONSTRAINT [PK_RefreshTokens] PRIMARY KEY ([Id]),
        CONSTRAINT [FK_RefreshTokens_Users_UserId] FOREIGN KEY ([UserId]) REFERENCES [Users] ([Id]) ON DELETE CASCADE
    );
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE TABLE [VaultItems] (
        [Id] uniqueidentifier NOT NULL,
        [UserId] uniqueidentifier NOT NULL,
        [Version] int NOT NULL,
        [Payload] varbinary(max) NOT NULL,
        [UpdatedAt] datetime2 NOT NULL,
        [IsDeleted] bit NOT NULL,
        [DeletedAt] datetime2 NULL,
        CONSTRAINT [PK_VaultItems] PRIMARY KEY ([UserId], [Id]),
        CONSTRAINT [FK_VaultItems_Users_UserId] FOREIGN KEY ([UserId]) REFERENCES [Users] ([Id]) ON DELETE CASCADE
    );
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE TABLE [VaultItemVersions] (
        [Id] bigint NOT NULL IDENTITY,
        [ItemId] uniqueidentifier NOT NULL,
        [UserId] uniqueidentifier NOT NULL,
        [Version] int NOT NULL,
        [Payload] varbinary(max) NOT NULL,
        [CreatedAt] datetime2 NOT NULL,
        CONSTRAINT [PK_VaultItemVersions] PRIMARY KEY ([Id]),
        CONSTRAINT [FK_VaultItemVersions_Users_UserId] FOREIGN KEY ([UserId]) REFERENCES [Users] ([Id]) ON DELETE CASCADE
    );
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE INDEX [IX_AuditEvents_UserId_At] ON [AuditEvents] ([UserId], [At]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE INDEX [IX_Devices_UserId] ON [Devices] ([UserId]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE UNIQUE INDEX [IX_MfaChallenges_TokenHash] ON [MfaChallenges] ([TokenHash]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE INDEX [IX_MfaChallenges_UserId] ON [MfaChallenges] ([UserId]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE INDEX [IX_PasswordHistory_UserId_CreatedAt] ON [PasswordHistory] ([UserId], [CreatedAt]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE UNIQUE INDEX [IX_RefreshTokens_TokenHash] ON [RefreshTokens] ([TokenHash]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE INDEX [IX_RefreshTokens_UserId] ON [RefreshTokens] ([UserId]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE UNIQUE INDEX [IX_Users_UserName] ON [Users] ([UserName]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE INDEX [IX_VaultItems_UserId_UpdatedAt] ON [VaultItems] ([UserId], [UpdatedAt]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    CREATE UNIQUE INDEX [IX_VaultItemVersions_UserId_ItemId_Version] ON [VaultItemVersions] ([UserId], [ItemId], [Version]);
END;
GO

IF NOT EXISTS (
    SELECT * FROM [__EFMigrationsHistory]
    WHERE [MigrationId] = N'20261128225554_InitialCreate'
)
BEGIN
    INSERT INTO [__EFMigrationsHistory] ([MigrationId], [ProductVersion])
    VALUES (N'20261128225554_InitialCreate', N'8.0.11');
END;
GO

COMMIT;
GO

