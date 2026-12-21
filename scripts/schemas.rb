require 'yaml'
require 'json'

def strict(schema)
  if schema['properties']
    unless schema['x-kubernetes-preserve-unknown-fields']
      schema['additionalProperties'] = false unless schema.key?('additionalProperties')
    end
    schema['properties'].each_value { |field| strict(field) }
  end
  strict(schema['items']) if schema['items']
  strict(schema['additionalProperties']) if schema['additionalProperties'].is_a?(Hash)
end

directory = ARGV.shift
api = JSON.parse(File.read(File.join(directory, 'extensions.json')))
schemas = api.fetch('components').fetch('schemas')
schemas.each_value { |schema| strict(schema) }
crd = schemas.keys.find { |name| name.end_with?('.CustomResourceDefinition') }
resource = {'$ref' => "#/components/schemas/#{crd}", 'components' => api['components']}
File.write(File.join(directory, 'apiextensions.k8s.io_customresourcedefinition_v1.json'), JSON.generate(resource))

ARGV.each do |file|
  File.read(file).split(/^---[ \t]*$/).each do |part|
    next unless part.match?(/^kind: CustomResourceDefinition$/)
    doc = YAML.safe_load(part)
    spec = doc.fetch('spec')
    spec.fetch('versions').each do |version|
      next unless version['served']
      schema = version.fetch('schema').fetch('openAPIV3Schema')
      fields = schema.fetch("properties")
      fields["apiVersion"] = {"enum" => [spec["group"] + "/" + version["name"]]}
      fields["kind"] = {"enum" => [spec["names"]["kind"]]}
      fields['metadata'] = {'$ref' => '#/components/schemas/io.k8s.apimachinery.pkg.apis.meta.v1.ObjectMeta'}
      schema['components'] = api['components']
      strict(schema)
      name = [spec['group'], spec['names']['kind'].downcase, version['name']].join('_')
      File.write(File.join(directory, name + '.json'), JSON.generate(schema))
    end
  end
end
