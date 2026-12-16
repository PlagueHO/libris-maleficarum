namespace LibrisMaleficarum.Infrastructure.Tests;

using Aspire.Hosting;
using Aspire.Hosting.Dotnet;

/// <summary>
/// Checks the AppHost resource model without starting containers or provisioning Azure resources.
/// </summary>
[TestClass]
[TestCategory("Unit")]
public class AppHostResourceTests
{
    [TestMethod]
    public async Task AppHost_DotnetProjects_PreserveServicePathsAndEmulatorPorts()
    {
        await using var builder = await DistributedApplicationTestingBuilder
            .CreateAsync<Projects.LibrisMaleficarum_AppHost>();

        var projects = builder.Resources.OfType<DotnetProjectResource>().ToDictionary(resource => resource.Name);
        projects.Keys.Should().BeEquivalentTo("api", "search-index-worker", "seed-importer");
        foreach (var project in projects.Values)
        {
            File.Exists(project.GetProjectMetadata().ProjectPath).Should().BeTrue();
        }

        Path.GetFileName(projects["api"].GetProjectMetadata().ProjectPath)
            .Should().Be("LibrisMaleficarum.Api.csproj");
        Path.GetFileName(projects["search-index-worker"].GetProjectMetadata().ProjectPath)
            .Should().Be("LibrisMaleficarum.SearchIndexWorker.csproj");
        Path.GetFileName(projects["seed-importer"].GetProjectMetadata().ProjectPath)
            .Should().Be("LibrisMaleficarum.Cli.csproj");

        var cosmosDb = builder.Resources.Single(resource => resource.Name == "cosmosdb");
        var endpoints = cosmosDb.Annotations.OfType<EndpointAnnotation>().ToDictionary(endpoint => endpoint.Name);
        endpoints["emulator"].Port.Should().Be(8081);
        endpoints["data-explorer"].Port.Should().Be(1234);
    }
}
